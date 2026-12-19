// This script lives in WebKit's client world, separate from HTML document scripts.
const LeafPage = (() => {
    document.addEventListener('click', event => {
        const a = event.target.closest?.('a[href]');
        if (!a || !event.isTrusted || event.button !== 0 || event.defaultPrevented) return;
        const raw = a.getAttribute('href').trim();
        if (!raw || /^(?!file:)[a-z][a-z0-9+.-]*:/i.test(raw)) return;
        event.preventDefault();
        window.webkit.messageHandlers.documentLink.postMessage(raw);
    },true);

    // Adjust only a centered page shell, never the nested cards or text columns.
    // A constructed sheet keeps the original DOM intact for incremental updates.
    let sheet;
    function layout() {
        sheet.replaceSync('');
        const body = document.body;
        const candidates = [body, ...body.children].filter(el =>
            el.matches('body,main,article,div') && el.offsetWidth >= 300);
        for (const el of candidates) {
            const box = el.getBoundingClientRect();
            if (box.left < 28 || Math.abs(innerWidth-box.right-box.left) > 3) continue;
            const style = getComputedStyle(el);
            if (style.position !== 'static' && style.position !== 'relative') continue;
            if (el !== body && !el.matches('main,article,.container,.wrapper,.wrap,.page,#app,#content') &&
                candidates.length !== 2) continue;
            const selector = el === body ? 'body' : 'body > :nth-child(' +
                ([...body.children].indexOf(el)+1) + ')';
            const gap = Math.max(0, 18 - parseFloat(style.paddingLeft));
            sheet.replaceSync(selector + '{width:auto!important;max-width:none!important;' +
                'margin-inline:' + gap + 'px!important}');
            break;
        }
    }
    function fit(enabled) {
        if (sheet) {
            removeEventListener('resize',layout);
            document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== sheet);
            sheet = null;
        }
        if (enabled) {
            sheet = new CSSStyleSheet();
            document.adoptedStyleSheets = [...document.adoptedStyleSheets,sheet];
            layout();
            addEventListener('resize',layout);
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
        if (sheet) layout();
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
    return {patch,locate,diagrams,fit,theme};
})();
