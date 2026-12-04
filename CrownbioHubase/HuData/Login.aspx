<%@ Page Language="C#" AutoEventWireup="true" CodeBehind="Login.aspx.cs" Inherits="PDXmodelBase.HuData.Login" %>

<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">

<html xmlns="http://www.w3.org/1999/xhtml">
<head runat="server">
    <title>Login</title>
    <link rel="shortcut icon" href="../images/favicon.svg" />
    <link rel="stylesheet" type="text/css" href="../Common/easyui-1.3.2/themes/particular_blue.css" />
    <script src="../Common/easyui-1.2.5/jquery-1.7.1.min.js" type="text/javascript"></script>
    <script type="text/javascript" src="../Common/easyui-1.2.5/jquery.easyui.min.js"></script>
    <link rel="stylesheet" type="text/css" href="../Common/easyui-1.2.5/themes/default/easyui.css" />
    <script type="text/javascript">
        $(function () {
            function isPlaceholer() {
                var input = document.createElement('input');
                return "placeholder" in input;
            }
            //不支持的代码
            if (!isPlaceholer()) {
                input("username", "Username"); //s即时input框的ID
                input("password", "Password"); //s即时input框的ID
            }
            function input(theInput, val) {
                var $input = $("#" + theInput + "");
                var val = val;
                $input.attr({ value: val });
                $input.focus(function () {
                    if ($input.val() == val) {
                        $(this).attr({ value: "" });
                    }
                }).blur(function () {
                    if ($input.val() == "") {
                        $(this).attr({ value: val });
                    }
                });
            }
        });
    </script>
    <link rel="stylesheet" type="text/css" href="../Common/css/hd-theme.css?v=20261204" />
    <link rel="stylesheet" type="text/css" href="../Common/css/hd-login.css?v=20261204" />

    <script type="text/javascript">
        function quickQueryCust(evt) {
            evt = (evt) ? evt : ((window.event) ? window.event : "") //兼容IE和Firefox获得keyBoardEvent对象
            var key = evt.keyCode ? evt.keyCode : evt.which; //兼容IE和Firefox获得keyBoardEvent对象的键值
            if (key == 13) { //判断是否是回车事件。
                userLogin_click();

            }
        }
    </script>




    <script type="text/javascript">
        // 登录结果统一处理
        function handleLoginResult(results, showError) {
            //表示从start，到end之间的字符串，包括start位置的字符但是不包括end位置的字符
            var msg = results.substring(0, results.indexOf(':'));
            //表示从start位置开始取length个字符串
            var days = results.substr(results.indexOf(':') + 1, results.length - results.indexOf(':') - 1);
            if (results == "Successful login") {
                window.location.href = "index.aspx";
            }
            else if (msg == "User Trial") {
                $.messager.alert("login", days + " days remaining for your trial period", "info", function () {
                    window.location.href = "index.aspx";
                });
            }
            else {
                showError(results);
            }
        }

        // Sign In With Microsoft（Azure AD）：账号以服务端校验后的 identity_token 中的邮箱为准，不提交用户名/密码
        function userLogin_auto(isAzureAd) {
            if (isAzureAd) {
                $.ajax({
                    type: "POST",
                    url: "userLogin.ashx?M=userLoginAuto",
                    success: function (results) {
                        handleLoginResult(results, function (err) {
                            // Azure 登录失败时在页面上提示（不弹框）
                            console.log("登录失败信息：", err);
                            $('#login-error').text(err).show();
                        });
                    }
                })
            }
        }

        // 账号 + 密码登录：仅限外部客户（校验本地密码哈希）；冠科员工只能用 Sign In With Microsoft
        function userLogin_click() {
            var name = $.trim($('#username').val());
            var pwd = $('#password').val();
            if (name != "" && pwd != "") {
                $.ajax({
                    type: "POST",
                    url: "userLogin.ashx?M=userLogin",
                    data: { name: name, pwd: pwd, remember: $('#id_remember').is(':checked') ? "true" : "false" },
                    success: function (results) {
                        handleLoginResult(results, function (err) {
                            $.messager.alert("info", err, "info", null);
                        });
                    },
                    error: function (xhr) {
                        $.messager.alert("info", xhr.responseText || "Login failed.", "info", null);
                    }
                })
            }
        }
    </script>

</head>
<body class="hd-auth">
    <!-- 动态背景：渐变底色 + 光晕 + 星点 + 飘落粒子（粒子由 hd-login-bg.js 生成） -->
    <div class="lb-bg" aria-hidden="true">
        <div class="lb-glow lb-glow-1"></div>
        <div class="lb-glow lb-glow-2"></div>
        <div class="lb-glow lb-glow-3"></div>
        <div class="lb-glow lb-glow-4"></div>
        <div class="lb-particles" id="lbParticles"></div>
    </div>
    <div class="hd-auth-wrap">
        <form id="login" class="hd-card" runat="server">
            <div class="hd-card-logo">
                <img src="../images/CROWN BIOSCIENCE - Final Corporate Logo - RGB.svg" alt="Crown Bioscience" />
            </div>
            <div class="hd-card-title">Access CrownBio <span class="hd-brand">HuData</span></div>
            <div id="azure-callout">
                CrownBio employees, please use <strong>Sign In With Microsoft</strong> to log in.<br />
                Username / password login is for external customers only.
            </div>
            <a id="azure-signin" href="https://uc.crownbio.com/sysuser/loginazure?r=hudata.crownbio.com/HuData/Login.aspx&amp;s=1&amp;l=en-US">
                <span class="ms-logo"></span>Sign In With Microsoft
            </a>
            <div id="login-error" style="display: none;"></div>
            <div id="divider">OR</div>
            <fieldset id="inputs">
                <input id="username" type="text" placeholder="Username" autofocus required />
                <input id="password" type="password" onkeydown="return quickQueryCust(event)" placeholder="Password" required />
            </fieldset>
            <fieldset id="actions">
                <input id="submit" type="button" value="Log In" onclick="userLogin_click()" />
                <div class="hd-login-row">
                    <label for="id_remember" title="If checked your username will be remembered on this computer for 1 week">
                        <input id="id_remember" name="id_remember" type="checkbox" />Remember Me
                    </label>
                    <a href="Forget.aspx" title="CrownBio employees: please reset your password at password.crownbio.com">Forgot your password?</a>
                </div>
                <div class="hd-login-register">
                    Not a user? <a href="Register.aspx">Register now!</a>
                </div>
                <div class="hd-login-note">We recommend Google Chrome or Firefox for the best browser experience on this website.</div>
            </fieldset>
        </form>
    </div>
    <div class="lb-footer">&copy; <%= DateTime.Now.Year %> Crown Bioscience Inc. All rights reserved.</div>
    <script type="text/javascript" src="../Common/js/hd-login-bg.js?v=20261204"></script>
</body>
</html>
