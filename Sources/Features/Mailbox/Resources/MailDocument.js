// Only this isolated world sees the source message. The web reader writes the sandboxed frame.
// WebKit sees only opaque document-local handles. Swift supplies the bytes on demand.
const sources = new Map();
function handle(source) {
    if (!sources.has(source)) sources.set(source, 'cid://mail/' + sources.size);
    return sources.get(source);
}
const paper = '#1c1c1e', ink = '#f2f2f7', lightInk = '#202124';
const mail = WebReader.sanitizeMail(html, {
    part: id => handle('cid:' + encodeURIComponent(id)),
    remote: canLoadRemote ? handle : undefined
}, {
    paper: WebReader.parseHex(paper), ink: WebReader.parseHex(ink), lightInk: WebReader.parseHex(lightInk)
});
const dark = darkMode && !lightPaper && mail.paper !== 'light';
const page = WebReader.frameDocument({html: mail.html, sources: []}, {
    colorScheme: dark ? 'dark' : 'light', paper: dark ? paper : '#fff',
    ink: dark ? ink : lightInk, lightInk, link: dark ? '#80bfff' : '#165bc2', lightLink: '#165bc2',
    font: '-apple-system-body', monospace: 'ui-monospace', quotes: 'shown'
});

// Wait until Swift has the handle table before starting any image requests.
window.showMail = () => {
    const frame = document.querySelector('iframe');
    const doc = frame.contentDocument;
    doc.open();
    // The web frame normally names the proxy's HTTPS paths. Native images never use HTTP.
    doc.write(page.start.replace('img-src data:;', 'img-src data: cid:;') + page.rest);
    doc.close();
    const root = doc.documentElement;
    // Reflow desktop tables before scaling the entire message. Keep mobile media queries.
    const base = doc.styleSheets[0];
    base.insertRule(':where(table:not([cellspacing])){border-spacing:0}');
    base.insertRule(':where(table:not([cellpadding]) > :is(thead,tbody,tfoot) > tr > :is(td,th)){padding:0}');
    for (const table of doc.querySelectorAll('table')) {
        const width = table.style.width || table.getAttribute('width');
        if (/^\d+(px)?$/.test(width)) {
            table.style.width = `min(100%, ${parseInt(width)}px)`;
        }
    }
    for (const cell of doc.querySelectorAll('td[style],th[style]')) {
        for (const edge of ['paddingLeft', 'paddingRight']) {
            const inset = cell.style[edge];
            if (inset.endsWith('px')) cell.style[edge] = `min(${inset}, 4vw)`;
        }
    }

    // As on the web, stop shrinking at half size and let the reader pan the remainder.
    const box = document.body;
    const sheet = frame.parentElement;
    let pending = 0;
    function fit() {
        pending = 0;
        const available = box.clientWidth;
        if (!available) return;
        frame.style.width = available + 'px';
        const natural = root.scrollWidth;
        let scale = 1;
        if (natural > available + 1) {
            frame.style.width = natural + 'px';
            if (root.scrollWidth <= natural + 1) scale = Math.max(0.5, available / natural);
            else frame.style.width = available + 'px';
        }
        const height = () => Math.ceil(root.getBoundingClientRect().height);
        const measured = height();
        frame.style.height = measured + 'px';
        if (height() > measured) frame.style.height = Math.min(measured, screen.height) + 'px';
        frame.style.transform = 'scale(' + scale + ')';
        sheet.style.width = Math.ceil(frame.offsetWidth * scale) + 'px';
        sheet.style.height = Math.ceil(frame.offsetHeight * scale) + 'px';
        window.webkit?.messageHandlers?.layout?.postMessage(sheet.offsetHeight);
    }
    fit();
    const schedule = () => { if (!pending) pending = requestAnimationFrame(fit); };
    const observer = new ResizeObserver(schedule);
    observer.observe(box);
    observer.observe(root);
    doc.addEventListener('load', schedule, true);
};
return {sources: Array.from(sources.keys()), blocked: !canLoadRemote && mail.blockedImages};
