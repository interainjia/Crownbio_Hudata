<%@ Page Language="C#" AutoEventWireup="true" CodeBehind="Forget.aspx.cs" Inherits="PDXmodelBase.HuData.Forget" %>

<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">

<html xmlns="http://www.w3.org/1999/xhtml">
<head runat="server">
<meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />
    <meta name="referrer" content="no-referrer" />
    <title>Reset Password</title>
    <link href="../Common/waiting/showLoading.css" rel="stylesheet" media="screen" />
	<link rel="stylesheet" type="text/css" href="../Common/easyui-1.2.5/themes/icon.css" />
	<link rel="stylesheet" type="text/css" href="../Common/easyui-1.2.5/demo/demo.css" />
    <link rel="stylesheet" type="text/css" href="../Common/easyui-1.2.5/themes/default/easyui.css" />
	<script type="text/javascript" src="../Common/easyui-1.2.5/jquery-1.7.1.min.js"></script>
      <%--<script type="text/javascript" src="../Common/waiting/jquery-1.3.2.min.js"></script>--%>
     <script type="text/javascript" src="../Common/waiting/jquery.showLoading.js"></script>
	<script type="text/javascript" src="../Common/easyui-1.2.5/jquery.easyui.min.js"></script>
    <link rel="stylesheet" type="text/css" href="../Common/easyui-1.3.2/themes/particular_blue.css" />
    <link rel="stylesheet" type="text/css" href="../Common/css/form.css" />
    <link rel="stylesheet" type="text/css" href="../Common/css/buttons.css"/>
    <style type="text/css">
	div#activity_pane {
           border: 0px solid #CCCCCC;
        }
	.loading-indicator-bars {
		background-image: url('../Common/waiting/image/loading-bars.gif');
		width: 150px;
	}

   </style>
    <style type="text/css">
         h2
         {
             font-size:28px;
         }
		textarea{
			width:230px;
			border:1px solid #ccc;
			padding:2px;
		}
		input				{ width: 220px; display: block; padding: 4px; margin: 0 0 10px 0; font-size: 18px;
					  color: #3a3a3a; font-family: Georgia, serif;}
input[type=checkbox]{ width: 20px; margin: 0; display: inline-block; }
					  
.button				{ background: url(images/button-bg.png) repeat-x top center; border: 1px solid #999;
					  -moz-border-radius: 5px; padding: 5px; color: black; font-weight: bold;
					  -webkit-border-radius: 5px; font-size: 13px;  width: 70px; }
.button:hover		{ background: white; color: black; }
	</style>

    <script type="text/javascript">
        function forgot_click() {
            var flag = true;
            $('#form1 input').each(function () {
                if ($(this).attr('required') || $(this).attr('validType')) {
                    if (!$(this).validatebox('isValid')) {
                        flag = false;
                        return;
                    }
                }
            });
            if (!flag) {
                alert('Please fill out the missing info as indicated.');
                return false;
            }

            if (flag) {

                var Email = $('#Email').val();

                if (Email != "") {
                    jQuery('#activity_pane').showLoading(
	 			         {
	 			             'addClass': 'loading-indicator-bars'
	 			         }
				        );
                    $.ajax({
                        type: "POST",
                        url: "userLogin.ashx?M=forgot",
                        data: { Email: Email
                        }, //参数
                        success: function (results) {
                            jQuery('#activity_pane').hideLoading();
                            $.messager.alert("forgot password", results, "info", null);
                           
                        }
                    })
                }
            }
        }
    </script>

    <script type="text/javascript">
        // 通过邮件中的重置链接设置新密码
        function GetQueryString(name) {
            var reg = new RegExp("(^|&)" + name + "=([^&]*)(&|$)");
            var r = window.location.search.substr(1).match(reg);
            if (r != null) return decodeURIComponent(r[2]); return null;
        }
        function reset_click() {
            var Password = $('#Password').val();
            if (!safePassword(Password)) {
                alert('Your password must contain at least 6 characters and be consist of both numbers and letters, e.g. Crown01. The password is case sensitive.');
                return false;
            }
            if (Password !== $('#ConfirmPassword').val()) {
                alert('Retype password must match to password.');
                return false;
            }
            $('#resetBtn').attr('disabled', 'disabled');
            $.ajax({
                type: "POST",
                url: "userLogin.ashx?M=resetPassword",
                data: { token: GetQueryString('token'), Password: Password },
                success: function (results) {
                    $('#resetBtn').removeAttr('disabled');
                    if (results == "Your password has been reset. Please log in with your new password.") {
                        $.messager.alert("reset password", results, "info", function () {
                            window.location.href = "Login.aspx";
                        });
                    } else {
                        $.messager.alert("reset password", results, "info", null);
                    }
                },
                error: function () {
                    $('#resetBtn').removeAttr('disabled');
                    alert('Failed to reset password, please try again.');
                }
            })
        }
    </script>

    <script type="text/javascript">
        $.extend($.fn.validatebox.defaults.rules, {
            safepass: {// 验证密码
                validator: function (value, param) {
                    return safePassword(value);
                },
                message: 'Your password must contain at least 6 characters and be consist of both numbers and letters, e.g. Crown01. The password is case sensitive.'
            },
            ConfirmPassword: {
                validator: function (value, param) {
                    return ConfirmPass(value);
                },
                message: 'Retype password must match to password.'
            },
            faxno: {// 验证传真 
                validator: function (value) {
                    //            return /^[+]{0,1}(\d){1,3}[ ]?([-]?((\d)|[ ]){1,12})+$/i.test(value); 
                    return /^((\(\d{2,3}\))|(\d{3}\-))?(\(0\d{2,3}\)|0\d{2,3}-)?[1-9]\d{6,7}(\-\d{1,4})?$/i.test(value);
                },
                message: 'Please enter a valid fax number.'
            },
            phone: {
                validator: function (value) {
                    return /((\d{11})|^((\d{7,8})|(\d{4}|\d{3})-(\d{7,8})|(\d{4}|\d{3})-(\d{7,8})-(\d{4}|\d{3}|\d{2}|\d{1})|(\d{7,8})-(\d{4}|\d{3}|\d{2}|\d{1}))$)/.test(value);
                },
                message: 'Please enter a valid phone number. e.g. 12345678901、1234-12345678-1234.'
            }
        });
        var safePassword = function (value) {
            return !(/^(([A-Z]*|[a-z]*|\d*|[-_\~!@#\$%\^&\*\.\(\)\[\]\{\}<>\?\\\/\'\"]*)|.{0,5})$|\s/.test(value));
        }
        var ConfirmPass = function (value) {
            var old = $('#Password').val();
            if (value !== old) {
                return false;
            }
            else {
                return true;
            }
        }
    </script>
    <script type="text/javascript">
        function GetCheckBoxListValue(objID) {
            var v = new Array();
            var CheckBoxList = document.getElementById(objID);
            if (CheckBoxList.tagName == "TABLE") {
                for (i = 0; i < CheckBoxList.rows.length; i++)
                    for (j = 0; j < CheckBoxList.rows[i].cells.length; j++)
                        if (CheckBoxList.rows[i].cells[j].childNodes[0])
                            if (CheckBoxList.rows[i].cells[j].childNodes[0].checked == true)
                                v.push(CheckBoxList.rows[i].cells[j].childNodes[1].innerHTML);
            }
            if (CheckBoxList.tagName == "SPAN") {
                for (i = 0; i < CheckBoxList.childNodes.length; i++)
                    if (CheckBoxList.childNodes[i].tagName == "INPUT")
                        if (CheckBoxList.childNodes[i].checked == true) {
                            i++;
                            v.push(CheckBoxList.childNodes[i].innerHTML);
                        }
            }
            return v;
        }
    </script>
    <link rel="icon" href="../images/favicon.ico?v=20261204" sizes="32x32" />
    <link rel="icon" href="../images/favicon.svg?v=20261204" type="image/svg+xml" />
    <!-- 统一界面样式 + 登录类页面动态背景、卡片 -->
    <link rel="stylesheet" type="text/css" href="../Common/css/hd-theme.css?v=20261204" />
    <link rel="stylesheet" type="text/css" href="../Common/css/hd-login.css?v=20261204" />
</head>
<body class="hd-auth">
    <!-- 动态背景（同登录页） -->
    <div class="lb-bg" aria-hidden="true">
        <div class="lb-glow lb-glow-1"></div>
        <div class="lb-glow lb-glow-2"></div>
        <div class="lb-glow lb-glow-3"></div>
        <div class="lb-glow lb-glow-4"></div>
        <div class="lb-particles" id="lbParticles"></div>
    </div>
<div class="hd-auth-wrap">
  <div class="hd-card hd-card-wide" style="width: 680px;">
    <div class="hd-card-logo">
        <img src="../images/CROWN BIOSCIENCE - Final Corporate Logo - RGB.svg" alt="Crown Bioscience" />
    </div>
    <form id="form1" runat="server">

    <div style="margin:0 auto; width: 100%;" id="activity_pane">
       <%-- 第一步：输入邮箱，发送重置链接 --%>
       <table id="request-pane" width="100%" border="0" align="center" cellpadding="0" cellspacing="1" class="tb1">
       <tr>
            <td class="hd-form-title" 
                colspan="2">Forgot Your Password?</td>  
       </tr>
		
       <tr>
            <td class="td_right"
                colspan="2">Please enter the email you gave us when you created this account. If we find an account with the email address, we will send you an email with a link to reset your password. CrownBio employees: please reset your password at <a href="https://password.crownbio.com">password.crownbio.com</a>.</td>
       </tr>
		
         <tr>
			<td class="td_left">Email:<span style="color:Red">*</span>&nbsp;</td>
			<td class="td_right"><input id="Email" class="easyui-validatebox"  required="true"  /></td>
		</tr>
        <tr>
            <td class="td_left">
               
            </td>
            <td class="td_right">
             <input id="forgot" type="button" value="Submit" onclick="forgot_click()" class="button orange"/>
               <input id="back" type="button" value="Back" class="button orange hd-secondary"  onclick="javascript:history.go(-1);"/>
            </td>
        </tr>
        </table>

       <%-- 第二步：从邮件链接打开（?token=...），设置新密码 --%>
       <table id="reset-pane" style="display:none;" width="100%" border="0" align="center" cellpadding="0" cellspacing="1" class="tb1">
       <tr>
            <td class="hd-form-title"
                colspan="2">Choose a New Password</td>
       </tr>
       <tr>
			<td class="td_left">New Password:<span style="color:Red">*</span>&nbsp;</td>
			<td class="td_right"><input id="Password" type="password" autocomplete="new-password" /></td>
		</tr>
       <tr>
			<td class="td_left">Confirm Password:<span style="color:Red">*</span>&nbsp;</td>
			<td class="td_right"><input id="ConfirmPassword" type="password" autocomplete="new-password" /></td>
		</tr>
        <tr>
            <td class="td_left"></td>
            <td class="td_right">
             <input id="resetBtn" type="button" value="Submit" onclick="reset_click()" class="button orange"/>
            </td>
        </tr>
        </table>

       <div id="reset-invalid" style="display:none; color:#c00; font-size:16px; margin:20px;"></div>
	</div>
    </form>
  </div>
</div>
    <div class="lb-footer">&copy; <%= DateTime.Now.Year %> Crown Bioscience Inc. All rights reserved.</div>
    <script type="text/javascript" src="../Common/js/hd-login-bg.js?v=20261204"></script>
</body>
</html>
