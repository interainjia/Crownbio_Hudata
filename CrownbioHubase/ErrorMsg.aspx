

<!DOCTYPE html>
<html>
<head>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8"/>
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>Session Expired</title>
    <link rel="icon" href="images/favicon.ico?v=20261204" sizes="32x32" />
    <link rel="icon" href="images/favicon.svg?v=20261204" type="image/svg+xml" />
    <!-- 与登录页一致的动态背景、卡片、按钮 -->
    <link rel="stylesheet" type="text/css" href="Common/css/hd-login.css?v=20261207" />
</head>
<body class="hd-auth">
    <div class="lb-bg" aria-hidden="true">
        <div class="lb-glow lb-glow-1"></div>
        <div class="lb-glow lb-glow-2"></div>
        <div class="lb-glow lb-glow-3"></div>
        <div class="lb-glow lb-glow-4"></div>
        <div class="lb-particles" id="lbParticles"></div>
    </div>
    <div class="hd-auth-wrap">
        <div class="hd-card hd-msg-card">
            <div class="hd-card-logo">
                <img src="images/CROWN BIOSCIENCE - Final Corporate Logo - RGB.svg" alt="Crown Bioscience" />
            </div>
            <div class="hd-msg-icon" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="30" height="30" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                    <circle cx="12" cy="12" r="9"></circle>
                    <polyline points="12 7 12 12 15.5 14"></polyline>
                </svg>
            </div>
            <div class="hd-card-title">Session Expired</div>
            <p class="hd-msg-text">The user session ID no longer exists, probably because the session was logged out.</p>
            <input type="button" value="Log In Again" class="hd-btn-primary" onclick="javascript:document.location.href = '/'" />
        </div>
    </div>
    <div class="lb-footer">&copy; <%= DateTime.Now.Year %> Crown Bioscience Inc. All rights reserved.</div>
    <script type="text/javascript" src="Common/js/hd-login-bg.js?v=20261204"></script>
</body>
</html>