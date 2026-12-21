// This script lives in WebKit's client world, separate from HTML document scripts.
const LeafPage = (() => {
    function handlesLink(raw) {
        // HTML needs native fragment navigation for hashchange, :target and history.
        if (leafIsHTML && raw.startsWith('#')) return false;
        return !!raw && !/^(?!file:)[a-z][a-z0-9+.-]*:/i.test(raw);
    }
    document.addEventListener('click', event => {
        const a = event.target.closest?.('a[href]');
        if (!a || !event.isTrusted || event.button !== 0 || event.defaultPrevented) return;
        const raw = a.getAttribute('href').trim();
        if (!handlesLink(raw)) return;
        event.preventDefault();
        window.webkit.messageHandlers.documentLink.postMessage(raw);
    },true);

    // Keep width overrides out of the document so switching back restores its exact CSS.
    let sheet, markdown;
    function layout() {
        if (markdown) {
            sheet.replaceSync('article[data-leaf]{max-width:none;padding-inline:clamp(14px,2vw,28px)}');
            return;
        }
        sheet.replaceSync('');
        const width = document.documentElement.clientWidth || innerWidth;
        const gutter = Math.max(14, Math.min(28, Math.round(width * .02)));
        const shells = 'main,article,[role="main"],#app,#root,#content,.container,.wrapper,.wrap,.page,.content,.markdown-body,.prose,.post-content,.article-content';
        // Measure each shell after widening its parent. A previously hidden max-width
        // can become the limiting width once the outer wrapper fills the window.
        function widen(el, selector, inset, depth) {
            const box = el.getBoundingClientRect();
            const style = getComputedStyle(el);
            if (!box.width || !['static','relative'].includes(style.position)) return;
            const overflow = box.width > width - 2 * inset + 1 && Math.abs(box.left - inset) < 3;
            if (!overflow && Math.abs(box.left + box.right - width) > 4) return;
            const left = parseFloat(style.paddingLeft), right = parseFloat(style.paddingRight);
            if (Math.abs(left - right) > 4) return;
            let edge = box.left + left;
            if (overflow || edge > 30) {
                const pad = Math.max(0, (edge > 30 && left >= 16 && left <= 28 ? left : gutter) - inset);
                sheet.insertRule(selector + '{box-sizing:border-box!important;width:100%!important;' +
                    'min-width:0!important;max-width:none!important;margin-inline:0!important;' +
                    'padding-inline:' + pad + 'px!important}');
                edge = inset + pad;
            }
            if (depth >= 5 || el.childElementCount > 64) return;
            const children = [...el.children].filter(child =>
                child.matches(shells + ',div,section,aside,nav,header,footer') && child.offsetWidth);
            // Don't treat an individual card in a list or a grid as the page.
            const manyArticles = children.filter(child => child.matches('article')).length > 1;
            for (const child of children) {
                if (child.matches('.card,aside,nav') || (manyArticles && child.matches('article'))) continue;
                const soleWrapper = children.length === 1 && child.matches('div,section') &&
                    (depth === 0 || el.matches('#app,#root') || (child.childElementCount <= 64 && [...child.children].some(c => c.matches(shells))));
                if (!soleWrapper && !child.matches(shells)) continue;
                const index = Array.prototype.indexOf.call(el.children, child) + 1;
                widen(child, selector + ' > :nth-child(' + index + ')', edge, depth + 1);
            }
        }
        if (document.body) widen(document.body, 'body', 0, 0);
    }
    function fit(enabled, isMarkdown) {
        if (sheet) {
            removeEventListener('resize',layout);
            document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== sheet);
            sheet = null;
        }
        markdown = isMarkdown;
        if (enabled) {
            sheet = new CSSStyleSheet();
            document.adoptedStyleSheets = [...document.adoptedStyleSheets,sheet];
            layout();
            if (!markdown) addEventListener('resize',layout);
        }
    }

    function locate(target) {
        const headings = [...document.querySelectorAll('h1,h2,h3,h4,h5,h6')];
        const key = s => s.trim().toLowerCase().replace(/\s+/g,'-');
        const element = document.getElementById(target) ||
            headings.find(h => key(h.textContent)===key(target)) || document.getElementsByName(target)[0];
        if (!element) return -1;
        scrollTo({top:scrollY+element.getBoundingClientRect().top-18,behavior:'instant'});
        return headings.indexOf(element);
    }

    // Preserve unchanged subtrees, including decoded images and completed diagrams.
    function reconcile(old, fresh) {
        if (old.isEqualNode(fresh)) return;
        if (old.nodeName !== fresh.nodeName || old.namespaceURI !== fresh.namespaceURI) {
            old.replaceWith(fresh); return;
        }
        if (old.nodeType !== 1) {old.nodeValue = fresh.nodeValue; return;}
        if (old.matches('pre.leaf-diagram') && fresh.matches('pre.leaf-diagram')) {
            if (old.querySelector('code')?.textContent !== fresh.querySelector('code')?.textContent)
                old.replaceWith(fresh);
            return;
        }
        for (const attr of [...old.attributes])
            if (!fresh.hasAttribute(attr.name)) old.removeAttribute(attr.name);
        for (const attr of fresh.attributes)
            if (old.getAttribute(attr.name)!==attr.value) old.setAttribute(attr.name,attr.value);
        const before = [...old.childNodes], after = [...fresh.childNodes];
        let left=0, end=before.length, next=after.length;
        while (left<end && left<next && before[left].isEqualNode(after[left])) left++;
        while (end>left && next>left && before[end-1].isEqualNode(after[next-1])) {end--;next--;}
        const common=Math.min(end,next);
        for(let i=left;i<common;i++) reconcile(before[i],after[i]);
        for(let i=common;i<end;i++) before[i].remove();
        for(let i=common;i<next;i++) old.insertBefore(after[i],before[end] || null);
    }
    function patch(source, headings, count) {
        const fresh = new DOMParser().parseFromString(source,'text/html');
        if (!fresh.head.isEqualNode(document.head) || fresh.compatMode !== document.compatMode) return false;
        const x=scrollX, y=scrollY;
        reconcile(document.documentElement,fresh.documentElement);
        if (sheet && !markdown) layout();
        LeafScroll.update(headings,count);
        window.scrollTo({left:x,top:y,behavior:'instant'});
        return true;
    }

    let serial=0;
    async function diagrams() {
        const blocks = document.querySelectorAll('article[data-leaf] pre.leaf-diagram:not([data-rendered])');
        if (!blocks.length) return 0;
        if (!serial) {
            mermaid.initialize({startOnLoad:false,securityLevel:'strict',theme:'neutral',
                flowchart:{htmlLabels:false},suppressErrorRendering:true});
        }
        for (const block of blocks) {
            if (!block.isConnected || block.dataset.rendered) continue;
            const code=block.querySelector('code');
            if (!code) continue;
            block.dataset.rendered='pending';
            const frame=document.createElement('div');
            try {
                const result=await mermaid.render('leafDiagram'+(++serial),code.textContent);
                if (!block.isConnected) continue;
                frame.innerHTML=result.svg;
                if (!frame.querySelector('svg')) throw new Error('缺少图形');
                block.dataset.rendered='ok';
                code.hidden=true;
            } catch(error) {
                block.dataset.rendered='error';
                frame.textContent='Mermaid 无法渲染，请检查语法。';
                frame.setAttribute('title',String(error));
            }
            block.append(frame);
        }
        return blocks.length;
    }
    let themeSheet;
    function theme(rules) {
        if (!themeSheet) {
            themeSheet = new CSSStyleSheet();
            document.adoptedStyleSheets = [...document.adoptedStyleSheets, themeSheet];
        }
        themeSheet.replaceSync(rules);
    }
    return {patch,locate,diagrams,fit,theme,handlesLink};
})();
