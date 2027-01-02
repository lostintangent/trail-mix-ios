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
const page = WebReader.frameDocument(mail, {
    colorScheme: dark ? 'dark' : 'light', paper: dark ? paper : '#fff',
    ink: dark ? ink : lightInk, lightInk, link: dark ? '#80bfff' : '#165bc2', lightLink: '#165bc2',
    font: '-apple-system-body', monospace: 'ui-monospace', quotes: 'shown'
});

// Wait until Swift has the handle table before starting any image requests.
window.showMail = () => {
    const frame = document.querySelector('iframe');
    const doc = frame.contentDocument;
    doc.open();
    doc.write(page.start + page.rest);
    doc.close();
    const root = doc.documentElement;

    // As on the web, stop shrinking at half size and let the reader pan the remainder.
    const minScale = 0.5;
    const box = document.body;
    const sheet = frame.parentElement;
    let pending = 0;
    function fit() {
        pending = 0;
        const available = box.clientWidth;
        if (!available) return;
        // Keep phone layout while measuring the message in a wider frame.
        WebReader.markNarrow(root, available);
        frame.style.width = available + 'px';
        const natural = root.scrollWidth;
        let scale = 1;
        if (natural > available + 1) {
            frame.style.width = natural + 'px';
            if (root.scrollWidth <= natural + 1) scale = Math.max(minScale, available / natural);
            else frame.style.width = available + 'px';
        }
        const height = () => Math.ceil(root.getBoundingClientRect().height);
        const measured = height();
        frame.style.height = measured + 'px';
        if (height() > measured) frame.style.height = Math.min(measured, screen.height) + 'px';
        frame.style.transform = 'scale(' + scale + ')';
        // Multiplying the scale back can add a pixel of horizontal scrolling.
        sheet.style.width = scale < 1 ? Math.max(available, Math.ceil(natural * minScale)) + 'px' : '';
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
