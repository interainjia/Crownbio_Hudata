// HuData 内容区统一样式的辅助脚本（样式见 Common/css/hd-theme.css）
// 1) easyui 表格加载提示改为 "Loading data..."（省略号由 CSS 动画逐个跳出）
// 2) 给主操作按钮（Search / Save / Submit / OK 等）加 hd-primary 类，显示为橙色渐变；其余按钮保持浅色描边
// 只加类名、改提示文字，不改任何事件和数据
(function () {
    var LOAD_MSG = 'Loading data<span class="hd-dots"></span>';

    function setLoadMsg($) {
        if (!$ || !$.fn) return;
        if ($.fn.datagrid && $.fn.datagrid.defaults) $.fn.datagrid.defaults.loadMsg = LOAD_MSG;
        if ($.fn.treegrid && $.fn.treegrid.defaults) $.fn.treegrid.defaults.loadMsg = LOAD_MSG;
        if ($.fn.propertygrid && $.fn.propertygrid.defaults) $.fn.propertygrid.defaults.loadMsg = LOAD_MSG;
    }

    // 页面里可能先后引用了两个 jQuery，两个都设置
    setLoadMsg(window.jQuery);
    if (window.$ && window.$ !== window.jQuery) setLoadMsg(window.$);

    var PRIMARY = /^(search|query|find|save|submit|ok|confirm|apply|import|upload|login|log in|update|add new|new request|booking|book|send)$/i;

    function textOf(el) {
        var t = el.value != null && el.tagName === 'INPUT' ? el.value : (el.textContent || el.innerText || '');
        return t.replace(/\s+/g, ' ').replace(/^\s+|\s+$/g, '');
    }

    function mark(root) {
        var list = (root || document).querySelectorAll('a.l-btn:not([data-hd]), input[type="button"]:not([data-hd]), input[type="submit"]:not([data-hd]), button:not([data-hd])');
        for (var i = 0; i < list.length; i++) {
            var el = list[i];
            el.setAttribute('data-hd', '1');
            if (el.tagName === 'A' && /\bl-btn-plain\b/.test(el.className)) continue;
            if (PRIMARY.test(textOf(el))) {
                el.className += ' hd-primary';
            }
        }
    }

    var pending = false;
    function schedule() {
        if (pending) return;
        pending = true;
        setTimeout(function () { pending = false; mark(document); }, 120);
    }

    function start() {
        setLoadMsg(window.jQuery);
        if (window.$ && window.$ !== window.jQuery) setLoadMsg(window.$);
        // easyui 在 DOM ready 时才把 <a class="easyui-linkbutton"> 变成 l-btn，所以稍后再扫一次
        mark(document);
        setTimeout(function () { mark(document); }, 300);
        if (window.MutationObserver) {
            new MutationObserver(schedule).observe(document.body, { childList: true, subtree: true });
        }
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', start);
    } else {
        start();
    }
})();
