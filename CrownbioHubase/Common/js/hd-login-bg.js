// 登录类页面动态背景：随机生成星点和飘落粒子（样式见 Common/css/hd-login.css）
(function () {
    function build() {
        var box = document.getElementById('lbParticles');
        if (!box || box.childNodes.length) return;

        function rand(min, max) { return min + Math.random() * (max - min); }

        var frag = document.createDocumentFragment();

        // 星点：集中在上半屏
        for (var i = 0; i < 28; i++) {
            var s = document.createElement('span');
            s.className = 'lb-star';
            s.style.left = rand(0, 100) + '%';
            s.style.top = rand(0, 45) + '%';
            var size = rand(1.5, 3.2);
            s.style.width = s.style.height = size + 'px';
            s.style.animationDuration = rand(2.5, 5.5) + 's';
            s.style.animationDelay = (-rand(0, 5)) + 's';
            frag.appendChild(s);
        }

        // 飘落粒子
        for (var j = 0; j < 36; j++) {
            var f = document.createElement('span');
            f.className = 'lb-flake';
            f.style.left = rand(0, 100) + '%';
            var d = rand(2, 4.5);
            f.style.width = f.style.height = d + 'px';
            f.style.opacity = rand(.4, .9);
            f.style.setProperty('--sway', rand(-30, 30).toFixed(0) + 'px');
            f.style.animationDuration = rand(12, 24) + 's';
            f.style.animationDelay = (-rand(0, 24)) + 's';
            frag.appendChild(f);
        }

        box.appendChild(frag);
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', build);
    } else {
        build();
    }
})();
