// Trail Mix web reader at 9c3179c8. See Scripts/reader-colors.sh.
var MailColors = (() => {
  var __defProp = Object.defineProperty;
  var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
  var __getOwnPropNames = Object.getOwnPropertyNames;
  var __hasOwnProp = Object.prototype.hasOwnProperty;
  var __export = (target, all) => {
    for (var name in all)
      __defProp(target, name, { get: all[name], enumerable: true });
  };
  var __copyProps = (to, from, except, desc) => {
    if (from && typeof from === "object" || typeof from === "function") {
      for (let key of __getOwnPropNames(from))
        if (!__hasOwnProp.call(to, key) && key !== except)
          __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
    }
    return to;
  };
  var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);

  // <stdin>
  var stdin_exports = {};
  __export(stdin_exports, {
    mailColors: () => mailColors,
    parseHex: () => parseHex,
    schemeOf: () => schemeOf
  });

  // src/shared/color.ts
  function parseHex(hex) {
    const match = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex.trim());
    const channel = (pair = "") => parseInt(pair, 16) / 255;
    return match ? { r: channel(match[1]), g: channel(match[2]), b: channel(match[3]) } : void 0;
  }
  function hexOf(color) {
    const byte = (v) => Math.round(v * 255).toString(16).padStart(2, "0");
    return `#${byte(color.r)}${byte(color.g)}${byte(color.b)}`;
  }
  function quantized({ r, g, b }) {
    const byte = (v) => Math.round(v * 255) / 255;
    return { r: byte(r), g: byte(g), b: byte(b) };
  }
  function over(top, alpha, under) {
    const mix = (a, b) => a * alpha + b * (1 - alpha);
    return { r: mix(top.r, under.r), g: mix(top.g, under.g), b: mix(top.b, under.b) };
  }
  function oklchOf({ r, g, b }) {
    const [lr, lg, lb] = [r, g, b].map(toLinear);
    const l = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
    const m = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
    const s = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
    const L = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s;
    const a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
    const bb = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
    const c = Math.hypot(a, bb);
    const h = c < 1e-4 ? 0 : (Math.atan2(bb, a) * 180 / Math.PI + 360) % 360;
    return { l: L, c: c < 1e-4 ? 0 : c, h };
  }
  function rgbOf(color) {
    const fits = (rgb2) => [rgb2.r, rgb2.g, rgb2.b].every((v) => v >= -1e-4 && v <= 1 + 1e-4);
    let rgb = unclamped(color);
    if (!fits(rgb)) {
      let [low, high] = [0, color.c];
      for (let step = 0; step < 24; step++) {
        const mid = (low + high) / 2;
        if (fits(unclamped({ ...color, c: mid }))) low = mid;
        else high = mid;
      }
      rgb = unclamped({ ...color, c: low });
    }
    const clamp = (v) => Math.min(1, Math.max(0, v));
    return { r: clamp(rgb.r), g: clamp(rgb.g), b: clamp(rgb.b) };
  }
  function readableShade(color, toward, reads) {
    const shown = quantized(color);
    if (reads(shown)) return shown;
    const { l, c, h } = oklchOf(color);
    const at = (lightness) => quantized(rgbOf({ l: lightness, c, h }));
    let [fails, passes] = [l, toward === "darker" ? 0 : 1];
    for (let step = 0; step < 24; step++) {
      const middle = (fails + passes) / 2;
      if (reads(at(middle))) passes = middle;
      else fails = middle;
    }
    return at(passes);
  }
  function contrast(a, b) {
    const [lighter, darker] = [luminance(a), luminance(b)].sort((x, y) => y - x);
    return (lighter + 0.05) / (darker + 0.05);
  }
  function luminance({ r, g, b }) {
    const [lr, lg, lb] = [r, g, b].map(toLinear);
    return 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
  }
  function unclamped({ l, c, h }) {
    const radians = h * Math.PI / 180;
    const a = c * Math.cos(radians);
    const b = c * Math.sin(radians);
    const l_ = (l + 0.3963377774 * a + 0.2158037573 * b) ** 3;
    const m_ = (l - 0.1055613458 * a - 0.0638541728 * b) ** 3;
    const s_ = (l - 0.0894841775 * a - 1.291485548 * b) ** 3;
    return {
      r: toGamma(4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_),
      g: toGamma(-1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_),
      b: toGamma(-0.0041960863 * l_ - 0.7034186147 * m_ + 1.707614701 * s_)
    };
  }
  function toLinear(v) {
    return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  }
  function toGamma(v) {
    const sign = v < 0 ? -1 : 1;
    const abs = Math.abs(v);
    return sign * (abs <= 31308e-7 ? abs * 12.92 : 1.055 * abs ** (1 / 2.4) - 0.055);
  }

  // src/features/reader/core/colors.ts
  var READS = 4.5;
  function liftedColor(color, dark) {
    const strongest = contrast(dark.ink, dark.paper);
    const wanted = Math.min(Math.max(contrast(color, WHITE), READS), strongest);
    if (wanted >= strongest && oklchOf(color).c < NEUTRAL_CHROMA) return dark.ink;
    return readableShade(color, "lighter", (shade) => contrast(shade, dark.paper) >= wanted);
  }
  function isPaperWhite(color) {
    return contrast(color, WHITE) < 1.05;
  }
  var SHADED = 1.4;
  function shadingOf(color, dark) {
    if (isPaperWhite(color)) return { as: "paper" };
    const { l, c, h } = oklchOf(color);
    if (l < LIGHT || c > TINT) return { as: "kept" };
    const lightest = Math.min(contrast(color, WHITE), SHADED) * contrast(dark.paper, BLACK);
    const muted = rgbOf({ l, c: c * MUTED, h });
    return {
      as: "darkened",
      color: readableShade(muted, "darker", (shade) => contrast(shade, BLACK) <= lightest)
    };
  }
  function shadedPaper(dark) {
    const lightest = SHADED * contrast(dark.paper, BLACK);
    return readableShade(dark.paper, "lighter", (shade) => contrast(shade, BLACK) >= lightest);
  }
  function onWhite({ rgb, alpha }) {
    return alpha >= 1 ? rgb : over(rgb, alpha, WHITE);
  }
  function schemeOf(value) {
    const words = value.toLowerCase().split(/[\s,]+/);
    if (words.includes("dark")) return "dark";
    return words.includes("light") ? "light" : void 0;
  }
  var KEEPS = /^(|inherit|initial|unset|revert|revert-layer|currentcolor|transparent|none)$/i;
  var ADAPTS = /^(light-dark\(.*|canvas|canvastext|linktext|visitedtext|activetext|buttonface|buttontext|buttonborder|field|fieldtext|highlight|highlighttext|selecteditem|selecteditemtext|mark|marktext|graytext|accentcolor|accentcolortext)$/i;
  var LINES = [
    "color",
    "-webkit-text-fill-color",
    "text-decoration-color",
    "border-top-color",
    "border-right-color",
    "border-bottom-color",
    "border-left-color",
    "outline-color",
    "column-rule-color"
  ];
  var COLORED = /* @__PURE__ */ new Set(["background-color", "background-image", ...LINES]);
  function mailColors(dark, shows) {
    const read = colorReader(MOST_COLORS);
    const lifted = /* @__PURE__ */ new Map();
    const behindText = { ...dark, paper: shadedPaper(dark) };
    let scheme;
    let keepsLight = false;
    const adapting = () => scheme === void 0 && !keepsLight;
    const stayLight = (value) => {
      keepsLight = true;
      return value;
    };
    const liftedOf = (css) => {
      let shade = lifted.get(css);
      if (shade === void 0) {
        const seen = read(css);
        shade = seen ? hexOf(liftedColor(onWhite(seen), behindText)) : null;
        lifted.set(css, shade);
      }
      return shade;
    };
    const kept = (ownsInk) => ({
      declarations: [["color-scheme", "light"]],
      needsInk: !ownsInk
    });
    const painted = (css, hasImage, ownsInk) => {
      const seen = KEEPS.test(css) || ADAPTS.test(css) ? null : read(css);
      if (seen === void 0) return null;
      const shown = seen && seen.alpha > 0 ? onWhite(seen) : void 0;
      if (hasImage) return shown ? kept(ownsInk) : null;
      if (!shown) return { declarations: [], needsInk: false };
      const shading = shadingOf(shown, dark);
      if (shading.as === "kept") return kept(ownsInk);
      const darkened = hexOf(shading.as === "paper" ? dark.paper : shading.color);
      return {
        declarations: [["background-color", `light-dark(${css}, ${darkened})`]],
        needsInk: false
      };
    };
    const declare = (value) => {
      if (scheme !== "dark") scheme = schemeOf(value) ?? scheme;
    };
    const scan = (rules) => {
      for (const rule of rules) {
        if ("style" in rule && rule.style instanceof CSSStyleDeclaration) {
          declare(rule.style.getPropertyValue("color-scheme"));
        }
        if ("cssRules" in rule && rule.cssRules instanceof CSSRuleList) scan(rule.cssRules);
      }
    };
    const adapt = (style) => {
      declare(style.getPropertyValue("color-scheme"));
      const unchanged = { changed: false, needsInk: false };
      if (!adapting()) return unchanged;
      const hidesColor = [...style].some(
        (name) => COLORED.has(name) && style.getPropertyValue(name) === ""
      );
      if (hidesColor) return stayLight(unchanged);
      const set = (name, value) => style.setProperty(name, value, style.getPropertyPriority(name));
      const ownsInk = !KEEPS.test(style.getPropertyValue("color").trim());
      const images = style.getPropertyValue("background-image").trim();
      const background = painted(
        style.getPropertyValue("background-color").trim(),
        !KEEPS.test(images) && shows(images),
        ownsInk
      );
      if (background === null) return stayLight(unchanged);
      for (const [name, value] of background.declarations) set(name, value);
      if (style.getPropertyValue("color-scheme") === "light") {
        return { changed: true, needsInk: background.needsInk };
      }
      const lines = [];
      for (const name of LINES) {
        const value = style.getPropertyValue(name).trim();
        if (KEEPS.test(value) || ADAPTS.test(value) || read(value)?.alpha === 0) continue;
        const shade = liftedOf(value);
        if (shade === null) return stayLight(unchanged);
        lines.push([name, `light-dark(${value}, ${shade})`]);
      }
      for (const [name, value] of lines) set(name, value);
      return { changed: background.declarations.length + lines.length > 0, needsInk: false };
    };
    const attribute = (name, value, ownsInk) => {
      if (!adapting()) return void 0;
      const css = legacyColor(value, read);
      const seen = css === void 0 ? void 0 : read(css);
      if (css === void 0 || !seen) return stayLight(void 0);
      if (seen.alpha === 0) return void 0;
      if (name === "background-color") {
        return painted(css, false, ownsInk) ?? stayLight(void 0);
      }
      const shade = liftedOf(css);
      if (shade === null) return stayLight(void 0);
      return { declarations: [["color", `light-dark(${css}, ${shade})`]], needsInk: false };
    };
    const image = () => {
      if (adapting()) keepsLight = true;
    };
    const listening = (css) => adapting() || scheme !== "dark" && /scheme/i.test(css);
    const paper = () => scheme !== "dark" && (keepsLight || scheme === "light") ? "light" : "theme";
    return { declare, scan, adapt, attribute, image, listening, paper };
  }
  function legacyColor(value, read) {
    const trimmed = value.trim();
    if (read(trimmed)) return trimmed;
    return /^[0-9a-f]{6}$/i.test(trimmed) ? `#${trimmed}` : void 0;
  }
  function colorReader(most = Infinity) {
    const context = new OffscreenCanvas(1, 1).getContext("2d", { willReadFrequently: true });
    const seen = /* @__PURE__ */ new Map();
    const draw = (css) => {
      if (!context) return void 0;
      context.fillStyle = "#010203";
      context.fillStyle = css;
      const first = String(context.fillStyle);
      context.fillStyle = "#040506";
      context.fillStyle = css;
      if (first !== String(context.fillStyle)) return void 0;
      context.clearRect(0, 0, 1, 1);
      context.fillRect(0, 0, 1, 1);
      const [r = 0, g = 0, b = 0, alpha = 0] = context.getImageData(0, 0, 1, 1).data;
      return { rgb: { r: r / 255, g: g / 255, b: b / 255 }, alpha: alpha / 255 };
    };
    return (css) => {
      if (!seen.has(css)) seen.set(css, seen.size < most ? draw(css) : void 0);
      return seen.get(css);
    };
  }
  var WHITE = { r: 1, g: 1, b: 1 };
  var BLACK = { r: 0, g: 0, b: 0 };
  var LIGHT = 0.8;
  var TINT = 0.1;
  var MUTED = 0.6;
  var MOST_COLORS = 1e3;
  var NEUTRAL_CHROMA = 0.04;
  return __toCommonJS(stdin_exports);
})();
