using System;
using System.Collections.Generic;
using System.Linq;
using System.Web;
using System.Web.Security;
using System.Web.SessionState;
using System.Collections;
using System.Net;
using PDXmodelBase.App_Start;
using System.Web.Http;

namespace PDXmodelBase
{
    public class Global : System.Web.HttpApplication
    {
       
        protected void Application_Start(object sender, EventArgs e)
        {
            Application["count"] = 0;
            Application["sid"] = null;
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;

            GlobalConfiguration.Configure(WebApiConfig.Register);

            // 把 SYS_USER 中旧版可逆 DES 密码一次性转换为 PBKDF2 加盐哈希（幂等，已转换的行会跳过）。
            // 放到后台线程执行，避免 PBKDF2 计算拖慢站点启动。
            System.Threading.Tasks.Task.Run(() =>
            {
                try
                {
                    Crownbio.BLL.ObjectBLL.MigrateLegacyPasswords();
                }
                catch (Exception ex)
                {
                    Crownbio.Utility.LogHelper.Log("Password migration failed: " + ex);
                }
            });
        }

        protected void Application_PreSendRequestHeaders(object sender, EventArgs e)
        {
            HttpApplication application = sender as HttpApplication;
            if (application != null && application.Context != null)
            {
                //移除Server
                application.Context.Response.Headers.Remove("Server");
            }

        }

        protected void Application_PostAuthorizeRequest()
        {
            HttpContext.Current.SetSessionStateBehavior(SessionStateBehavior.Required);
        }

        /// <summary>
        /// 无需登录即可访问的页面/处理程序（登录、注册、找回密码、注销、错误页）。
        /// 其余 .aspx / .ashx / .asmx 一律要求已登录（Session 中有 HudataUserInfo）。
        /// /actionapi/* （Web API）不经过此处校验，由 HudataController 的 X-API-Key 校验。
        /// </summary>
        private static readonly HashSet<string> AnonymousPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "~/HuData/Login.aspx",
            "~/HuData/Register.aspx",
            "~/HuData/Forget.aspx",
            "~/HuData/userLogin.ashx",
            "~/HuData/Logout1.ashx",
            "~/Error.aspx",
            "~/ErrorMsg.aspx",
        };

        private static readonly HashSet<string> GuardedExtensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            ".aspx", ".ashx", ".asmx", ".svc", ".asp", ".cshtml", ".vbhtml", ".soap", ".rem",
        };

        /// <summary>
        /// 统一登录校验：原来各 .ashx（importDB 上传、Getdatagrid、Person 等）均未校验登录，可被匿名调用；
        /// 各 .aspx 只在首次加载（!IsPostBack）时校验，回发事件未校验。
        /// </summary>
        protected void Application_PostAcquireRequestState(object sender, EventArgs e)
        {
            HttpContext context = HttpContext.Current;
            if (context == null)
            {
                return;
            }
            string path = context.Request.AppRelativeCurrentExecutionFilePath ?? "";
            string ext = System.IO.Path.GetExtension(path);
            if (!GuardedExtensions.Contains(ext) || AnonymousPaths.Contains(path))
            {
                return;
            }

            Crownbio.Model.SYS_USER user = context.Session == null ? null : context.Session["HudataUserInfo"] as Crownbio.Model.SYS_USER;
            if (user != null && user.IS_Login)
            {
                return;
            }

            context.Response.Clear();
            if (ext.Equals(".aspx", StringComparison.OrdinalIgnoreCase))
            {
                // 页面通常在 iframe（tab）中打开，与各页面原有处理一致：整页跳转到登录超时提示页
                context.Response.ContentType = "text/html";
                context.Response.Write("<script type='text/javascript'>top.location.href='" + VirtualPathUtility.ToAbsolute("~/ErrorMsg.aspx") + "?LoginType=1';</script>");
            }
            else
            {
                context.Response.StatusCode = 401;
                context.Response.ContentType = "text/plain";
                context.Response.Write("Your session has expired. Please log in again.");
            }
            context.ApplicationInstance.CompleteRequest();
        }

        protected void Session_Start(object sender, EventArgs e)
        {
         


        }

        protected void Application_BeginRequest(object sender, EventArgs e)
        {

        }

        protected void Application_AuthenticateRequest(object sender, EventArgs e)
        {

        }

        protected void Application_Error(object sender, EventArgs e)
        {

        }

        protected void Session_End(object sender, EventArgs e)
        {
            if (Application["sid"] != null)
            {
                if (((ArrayList)Application["sid"]).Contains(Session.SessionID))
                {
                    Application.Lock();
                    //减少一个在线人数
                    ((ArrayList)Application["sid"]).Remove(Session.SessionID);
                    Application["count"] = (int)Application["count"] - 1;
                    //解锁
                    Application.UnLock();
                    //对Appliaction加锁以防止并行性
                }
            }
        }


        protected void Application_End(object sender, EventArgs e)
        {

        }
    }
}