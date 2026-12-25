// Executed by the app in an isolated world. The sender's markup only enters an inert template.
// Copy known elements into a new tree. Nothing from the template is adopted or evaluated.
const template = document.createElement('template');
template.innerHTML = html;
const tags = new Set('a abbr address article b bdi bdo blockquote br caption center cite code col colgroup dd del div dl dt em figcaption figure footer h1 h2 h3 h4 h5 h6 header hr i img ins kbd li main mark ol p pre q s section small span strong sub sup table tbody td tfoot th thead tr u ul wbr'.split(' '));
const drop = new Set('script style template iframe object embed svg math audio video noscript canvas head title meta link base input button select textarea'.split(' '));
const style = ['color', 'background-color', 'font-size', 'font-weight', 'font-style', 'font-family',
    'line-height', 'text-decoration', 'text-align', 'vertical-align', 'border-radius', 'border',
    'border-top', 'border-bottom', 'border-collapse', 'padding', 'margin', 'letter-spacing'];
const sources = new Map();
const mail = document.getElementById('mail');

// Use the web reader's contrast and tint rules on the sanitized declarations only.
// Background images and sender stylesheets never cross the native reader's allowlist.
const colors = MailColors.mailColors({
    paper: MailColors.parseHex('#1c1c1e'),
    ink: MailColors.parseHex('#f2f2f7'),
    lightInk: MailColors.parseHex('#202124')
}, () => false);
const schemes = Array.from(template.content.querySelectorAll('meta[name="color-scheme" i],meta[name="supported-color-schemes" i]'),
    meta => MailColors.schemeOf(meta.content));
if (lightPaper || (schemes.includes('light') && !schemes.includes('dark'))) colors.declare('light');

// Inspect the inert source before stripping styles and hidden ancestors. Never submit
// a tracked URL to the image proxy, even if it also appears in a visible element.
const trackers = new Set();
const unseen = unseenImages(() => Array.from(template.content.querySelectorAll('style'), el => el.textContent));
for (const image of template.content.querySelectorAll('img[src]')) {
    const url = webAddress(image.getAttribute('src').trim());
    if (url && (isTrackingAddress(url) || unseen(image))) trackers.add(url.href);
}

function webAddress(raw) {
    try {
        const url = new URL(raw.startsWith('//') ? 'https:' + raw : raw);
        if (/^https?:$/.test(url.protocol) && !url.username && !url.password) return url;
    } catch {}
}

function copy(node, parent, depth) {
    if (node.nodeType === Node.TEXT_NODE) {
        parent.append(document.createTextNode(node.textContent));
        return;
    }
    if (depth > 80 || !(node instanceof HTMLElement)) return;
    const tag = node.localName;
    if (drop.has(tag) || node.hidden || node.style.display === 'none' ||
        node.style.visibility === 'hidden' || node.style.opacity === '0') return;
    const element = document.createElement(tags.has(tag) ? tag : 'span');
    for (const property of style) {
        const value = node.style.getPropertyValue(property);
        if (value && !/[\\@]|url\s*\(|var\s*\(/i.test(value)) element.style.setProperty(property, value);
    }
    for (const [attribute, property] of [['bgcolor', 'background-color'], ['color', 'color']]) {
        const raw = node.getAttribute(attribute)?.trim();
        if (raw && !element.style.getPropertyValue(property)) {
            element.style.setProperty(property, /^[0-9a-f]{6}$/i.test(raw) ? '#' + raw : raw);
        }
    }
    if (MailColors.schemeOf(node.style.colorScheme) === 'light') colors.declare('light');
    if (element.style.length && colors.adapt(element.style).needsInk) element.style.color = '#202124';
    if (node.hasAttribute('align')) element.style.textAlign = node.getAttribute('align');
    if (tag === 'table') element.style.textAlign = node.style.textAlign || 'start';
    if (tag === 'td' && node.querySelector(':scope > table')) element.style.paddingInline = '10px';
    if (node.dir) element.dir = node.dir;
    if (tag === 'td' || tag === 'th') element.colSpan = Math.min(16, node.colSpan);
    if (tag === 'a') {
        const href = webAddress(node.getAttribute('href') || '');
        if (href) {
            element.href = href.href;
            element.rel = 'noreferrer noopener';
        }
    }
    if (tag === 'img') {
        const raw = (node.getAttribute('src') || '').trim();
        const cid = /^cid:/i.test(raw);
        const url = webAddress(raw);
        if (!cid && (!url || trackers.has(url.href))) return;
        const source = cid ? raw : url.href;
        if (!sources.has(source)) sources.set(source, sources.size);
        element.dataset.image = String(sources.get(source));
        element.alt = node.alt || '';
        const width = node.getAttribute('width') || node.style.width;
        if (/^\d{1,4}(?:px|%)?$/.test(width)) element.style.width = /^\d+$/.test(width) ? width + 'px' : width;
    }
    parent.append(element);
    for (const child of node.childNodes) copy(child, element, depth + 1);
}

for (const node of template.content.childNodes) copy(node, mail, 0);
if (colors.paper() === 'light') document.documentElement.style.colorScheme = 'only light';
const observer = new ResizeObserver(() => window.webkit.messageHandlers.layout.postMessage(Math.ceil(mail.getBoundingClientRect().height)));
observer.observe(mail);
return { sources: Array.from(sources.keys()), trackers: trackers.size };
