using System;
using System.Collections.Generic;
using System.Linq;
using System.Web;
using System.Web.UI;
using System.Web.UI.WebControls;

namespace PDXmodelBase.HuData
{
    public partial class Register : System.Web.UI.Page
    {
        protected void Page_Load(object sender, EventArgs e)
        {
            // 只允许 SSO 登录，注册 / 找回密码已停用，跳回登录页
            Response.Redirect("Login.aspx", true);
        }
    }
}