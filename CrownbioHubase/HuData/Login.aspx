<%@ Page Language="C#" AutoEventWireup="true" CodeBehind="Login.aspx.cs" Inherits="PDXmodelBase.HuData.Login" %>

<!DOCTYPE html>

<html lang="en">
<head runat="server">
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>Sign in · HuData | Crown Bioscience</title>
    <link rel="shortcut icon" href="../images/favicon.svg" />
    <link rel="stylesheet" type="text/css" href="../Common/easyui-1.3.2/themes/particular_blue.css" />
    <script src="../Common/easyui-1.2.5/jquery-1.7.1.min.js" type="text/javascript"></script>
    <script type="text/javascript" src="../Common/easyui-1.2.5/jquery.easyui.min.js"></script>
    <link rel="stylesheet" type="text/css" href="../Common/easyui-1.2.5/themes/default/easyui.css" />
    <link rel="stylesheet" type="text/css" href="../Common/css/hd-theme.css?v=20261204" />
    <link rel="stylesheet" type="text/css" href="../Common/css/hd-signin.css?v=20261224a" />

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
                            $('#login-status').text('');
                            $('#login-error').text(err).show();
                        });
                    }
                })
            }
        }
    </script>

</head>
<body class="hd-signin">
    <div class="si-page">
        <div class="si-fx" id="siFx" aria-hidden="true">
            <span class="si-glow si-glow-1"></span>
            <span class="si-glow si-glow-2"></span>
            <span class="si-glow si-glow-3"></span>
            <span class="si-glow si-glow-4"></span>
            <span class="si-stripe"></span>
        </div>
        <img class="si-logo" src="../images/crown-logo-white.svg" alt="Crown Bioscience" />
        <form id="login" class="si-panel" runat="server">
            <h1>HuData</h1>
            <a id="azure-signin" href="https://uc.crownbio.com/sysuser/loginazure?r=hudata.crownbio.com/HuData/Login.aspx&amp;s=1&amp;l=en-US">
                <span class="ms-tile" aria-hidden="true"><span class="ms-logo"></span></span>Sign in with Microsoft
            </a>
            <div id="login-status" role="status"></div>
            <div id="login-error" role="alert" style="display: none;"></div>
        </form>
        <div class="si-footer">&copy; <%= DateTime.Now.Year %> Crown Bioscience</div>
    </div>
    <script type="text/javascript">
        // 按钮下方的状态提示：退出登录后、跳转到 Microsoft 时
        (function () {
            var btn = document.getElementById('azure-signin');
            var status = document.getElementById('login-status');
            if (/[?&]signedout=1(&|$)/.test(window.location.search)) {
                status.textContent = 'You have signed out.';
            }
            btn.addEventListener('click', function (e) {
                // 在新标签页 / 新窗口打开时，本页不会跳转
                if (e.ctrlKey || e.shiftKey || e.metaKey) return;
                document.getElementById('login-error').style.display = 'none';
                status.textContent = 'Redirecting to Microsoft…';
                btn.setAttribute('aria-busy', 'true');
            });
            // 从 Microsoft 页面点浏览器“后退”回来时，恢复按钮
            window.addEventListener('pageshow', function (e) {
                if (e.persisted) {
                    status.textContent = '';
                    btn.removeAttribute('aria-busy');
                }
            });
        })();

        // 背景四角星：固定位置，错开闪烁
        (function () {
            var colors = ['#7CF5C4', '#4FE3A8', '#9B7BFF'], html = '';
            for (var i = 0; i < 18; i++) {
                if (i === 4) continue; // 这颗正好落在标题后面
                var size = 16 + (i % 3) * 6;
                html += '<svg class="si-star" width="' + size + '" height="' + size + '" viewBox="-8 -8 16 16" style="left:' + (5 + i * 11) % 92
                    + '%;top:' + (8 + (i * 9) % 64) + '%;color:' + colors[i % 3] + ';animation-duration:' + (3 + i % 3) + 's;animation-delay:-' + (i * 1.37 % 10).toFixed(2)
                    + 's"><path fill="currentColor" d="M0 -4C.48 -.48 .48 -.48 4 0C.48 .48 .48 .48 0 4C-.48 .48 -.48 .48 -4 0C-.48 -.48 -.48 -.48 0 -4Z"/></svg>';
            }
            document.getElementById('siFx').insertAdjacentHTML('beforeend', html);
        })();
    </script>
</body>
</html>
