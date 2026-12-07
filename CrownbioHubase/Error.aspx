<%@ Page Language="C#" AutoEventWireup="true" CodeBehind="Error.aspx.cs" Inherits="PDXmodelBase.Error" %>

<!DOCTYPE html>

<html xmlns="http://www.w3.org/1999/xhtml" >
<head id="Head1" runat="server">
    <meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>Error</title>
    <link rel="icon" href="images/favicon.ico?v=20261204" sizes="32x32" />
    <link rel="icon" href="images/favicon.svg?v=20261204" type="image/svg+xml" />
    <!-- 浅色提示页：页内标签（iframe）中显示，复用登录类页面的卡片样式 -->
    <link rel="stylesheet" type="text/css" href="Common/css/hd-login.css?v=20261207" />
</head>
<body class="hd-msg-page">
    <form id="form1" runat="server">
    <div class="hd-msg-wrap">
        <div class="hd-card hd-msg-card">
            <% bool denied = Request["LoginType"] == "2"; %>
            <div class="hd-msg-icon<%= denied ? "" : " hd-msg-icon-error" %>" aria-hidden="true">
                <% if (denied) { %>
                <svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                    <rect x="5" y="11" width="14" height="10" rx="2"></rect>
                    <path d="M8 11V7a4 4 0 0 1 8 0v4"></path>
                </svg>
                <% } else { %>
                <svg viewBox="0 0 24 24" width="28" height="28" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                    <circle cx="12" cy="12" r="9"></circle>
                    <line x1="12" y1="7.5" x2="12" y2="13"></line>
                    <line x1="12" y1="16.5" x2="12" y2="16.5"></line>
                </svg>
                <% } %>
            </div>
            <div class="hd-card-title"><%= denied ? "Access Denied" : "Error" %></div>
            <div class="hd-msg-text">
                <asp:Label id="lblMsg" runat="server"></asp:Label>
            </div>
        </div>
    </div>
    </form>
</body>
</html>