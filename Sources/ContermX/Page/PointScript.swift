/// What tells of a part of a page that somebody points at: where it is, what to
/// call it, how to find it again, and which file it was made from.
enum PointScript {
    /// In the app's own world, beside `PageScript.hand`, whose words for things it has.
    static let hand = #"""
    window.cxPoint ??= (() => {
      const { find, name, kind, tag, clean, cut, number, where, within } = cxPage.words;
      const parent = e => e.parentElement ?? (e.getRootNode().host || e.ownerDocument.defaultView?.frameElement) ?? null;
      const top = e => tag(e) === 'html' || tag(e) === 'body';

      // MARK: What is there

      const under = (x, y) => {
        let d = document, e = d.elementFromPoint(x, y);
        for (;;) {
          if (e?.shadowRoot) { const i = e.shadowRoot.elementFromPoint(x, y); if (i && i !== e) { e = i; continue; } }
          if (e && tag(e) === 'iframe') {
            let inner; try { inner = e.contentDocument; } catch { }
            if (inner) { const r = e.getBoundingClientRect(); x -= r.x; y -= r.y; const i = inner.elementFromPoint(x, y); if (i) { e = i; continue; } }
          }
          return e;
        }
      };
      const same = (a, b) => Math.abs(a.x - b.x) < 1 && Math.abs(a.y - b.y) < 1 && Math.abs(a.width - b.width) < 1 && Math.abs(a.height - b.height) < 1;
      /// The part, and what is around it: each one that can be told from the one within.
      const around = e => {
        const out = [];
        for (let n = e; n && !top(n); n = parent(n)) if (n.getClientRects().length && !(out.length && same(where(out.at(-1)), where(n)))) out.push(n);
        return out.length ? out : e ? [e] : [];
      };

      // What a build made up says nothing to whoever looks for it.
      const isMade = c => c.length > 64 || !/^[a-zA-Z][\w-]*$/.test(c) || /^(css|sc|jsx|jss|svelte|astro|data-v|chakra|emotion|makeStyles)-/.test(c) || /_[\w-]{5,}$/.test(c) || /(?=[\w-]*\d)(?=[\w-]*[a-z])[a-z0-9]{7,}$/i.test(c);
      const classes = e => [...e.classList].filter(c => !isMade(c));
      const short = e => tag(e) + (e.id && !isMade(e.id) ? '#' + e.id : classes(e).slice(0, 2).map(c => '.' + c).join(''));
      const selector = e => {
        const root = e.getRootNode(), one = s => { try { return root.querySelectorAll(s).length === 1; } catch { return false; } };
        const steps = [];
        for (let n = e; n?.nodeType === 1; n = n.parentElement) {
          const test = ['data-testid', 'data-test', 'data-cy'].find(a => /^[\w-]{1,64}$/.test(n.getAttribute(a) ?? ''));
          let s = n.id && !isMade(n.id) ? '#' + CSS.escape(n.id) : test ? `[${test}="${CSS.escape(n.getAttribute(test))}"]` : tag(n) + classes(n).slice(0, 2).map(c => '.' + CSS.escape(c)).join('');
          if (one([s, ...steps].join(' > '))) return [s, ...steps].join(' > ');
          const like = n.parentElement ? [...n.parentElement.children].filter(o => o.tagName === n.tagName) : [];
          if (like.length > 1) s += `:nth-of-type(${like.indexOf(n) + 1})`;
          steps.unshift(s);
          if (one(steps.join(' > '))) return steps.join(' > ');
        }
        return steps.join(' > ');
      };
      /// The way to it, to be gone again in the page's own world, which has no
      /// other name for it.
      const way = e => {
        const out = [];
        for (let n = e; n;) {
          const p = n.parentNode;
          if (!p) break;
          out.unshift([...p.children].indexOf(n));
          if (p.host) { out.unshift('shadow'); n = p.host; }
          else if (p.nodeType === 9) { const f = p.defaultView?.frameElement; if (!f) break; out.unshift('frame'); n = f; }
          else n = p;
        }
        return out;
      };

      const hex = c => {
        const m = /^rgba?\((\d+), (\d+), (\d+)(?:, ([\d.]+))?\)$/.exec(c);
        if (!m) return c;
        const s = '#' + [m[1], m[2], m[3]].map(n => (+n).toString(16).padStart(2, '0')).join('');
        return m[4] == null ? s : +m[4] === 0 ? '' : `${s} at ${Math.round(m[4] * 100)}%`;
      };
      const look = e => {
        const s = getComputedStyle(e), out = [];
        let behind = '';
        for (let n = e; n && !behind; n = parent(n)) behind = hex(getComputedStyle(n).backgroundColor);
        if (clean(e.innerText)) out.push(`text ${s.fontSize}/${s.lineHeight} ${s.fontWeight} ${cut(s.fontFamily.split(',')[0].replace(/["']/g, ''), 40)}, ${hex(s.color)}` + (behind ? ` on ${behind}` : ''));
        else if (behind) out.push(`on ${behind}`);
        for (const [n, v] of [['padding', s.padding], ['margin', s.margin], ['radius', s.borderRadius], ['gap', s.gap]]) if (v && !/^(0px|normal)( 0px| normal)*$/.test(v)) out.push(`${n} ${v}`);
        if (/flex|grid/.test(s.display)) out.push(s.display + (s.display.includes('flex') && s.flexDirection !== 'row' ? ' ' + s.flexDirection : ''));
        return out.join('; ');
      };
      const words = e => {
        const k = kind(e, getComputedStyle(e)), t = tag(e);
        return k ?? (/^h[1-6]$/.test(t) || e.getAttribute('role') === 'heading' ? 'heading' : { img: 'image', svg: 'image', canvas: 'drawing', p: 'text', span: 'text', form: 'form', nav: 'navigation', table: 'table', tr: 'row', td: 'cell', li: 'item', ul: 'list', ol: 'list' }[t] ?? 'part');
      };
      /// Its own words, short, or else those of what is in it.
      const said = e => cut(name(e) || clean(e.innerText), 80);

      // MARK: Pointing

      let line = [], at = 0;
      const seen = () => {
        const e = line[at];
        if (!e?.isConnected) return {};
        const r = where(e);
        return { at: r, what: short(e), said: words(e), size: `${Math.round(r.width)} × ${Math.round(r.height)}`, wider: at + 1 < line.length, closer: at > 0 };
      };
      const told = e => {
        const r = where(e);
        return { at: r, part: number(e), selector: selector(e), what: short(e), kind: words(e), said: said(e), look: look(e),
                 width: Math.round(r.width), height: Math.round(r.height), wide: Math.round(innerWidth), way: way(e) };
      };

      // MARK: What was said something about

      const kept = new Map();
      let marks = [], due = false;
      const tell = () => {
        if (due) return;
        due = true;
        // Nothing is drawn while nobody sees it.
        (document.hidden ? f => setTimeout(f, 50) : requestAnimationFrame)(() => { due = false; try { webkit.messageHandlers.contermPoint.postMessage(places()); } catch { } });
      };
      const element = m => {
        let e = kept.get(m.at)?.deref();
        if (e?.isConnected) return e;
        try { e = document.querySelector(m.at); } catch { e = null; }
        if (e) kept.set(m.at, new WeakRef(e));
        return e;
      };
      const places = () => Object.fromEntries(marks.map(m => { const e = element(m); return [m.id, e && within(e) ? where(e) : null]; }));
      let ears;
      return {
        aim: (x, y) => {
          const e = under(x, y);
          if (!e) { line = []; return {}; }
          if (line[0] !== e) { line = around(e); at = 0; }
          return seen();
        },
        turn: by => { at = Math.min(Math.max(at + by, 0), Math.max(line.length - 1, 0)); return seen(); },
        pick: () => {
          const e = line[at];
          if (!e?.isConnected) return {};
          const t = told(e);
          kept.set(t.selector, new WeakRef(e));
          return { ...t, last: cxPage.last() };
        },
        /// What a frame that was drawn has in it: the smallest part that has all of
        /// it around, and the outermost ones within.
        frame: (x, y, w, h) => {
          const holds = (r, x, y, w, h) => r.x <= x + 1 && r.y <= y + 1 && r.x + r.width >= x + w - 1 && r.y + r.height >= y + h - 1;
          let e = under(x + w / 2, y + h / 2);
          while (e && !top(e) && !holds(where(e), x, y, w, h)) e = parent(e);
          e ??= document.body;
          const inside = [];
          const walk = n => { for (const c of n.children) { const r = where(c); if (r.width && r.height && holds({ x, y, width: w, height: h }, r.x, r.y, r.width, r.height)) inside.push(c); else walk(c); } };
          walk(e);
          const t = told(e);
          kept.set(t.selector, new WeakRef(e));
          return { ...t, at: { x, y, width: w, height: h }, width: Math.round(w), height: Math.round(h), kind: 'area', what: short(e), look: '',
                   said: cut(inside.map(i => clean(i.innerText)).filter(Boolean).join(' · '), 200), inside: inside.slice(0, 8).map(i => selector(i)), last: cxPage.last() };
        },
        track: list => {
          marks = list;
          if (marks.length && !ears) {
            ears = new AbortController();
            for (const n of ['scroll', 'resize', 'transitionend', 'animationend', 'load']) addEventListener(n, tell, { capture: true, passive: true, signal: ears.signal });
            const o = new MutationObserver(tell);
            o.observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open'] });
            ears.signal.addEventListener('abort', () => o.disconnect());
          } else if (!marks.length) { ears?.abort(); ears = null; }
          return { places: places() };
        },
        reveal: at => { element({ at })?.scrollIntoView({ block: 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth' }); },
        original,
      };

      // MARK: The file it was written in

      function numbers(s) {
        const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/', out = [];
        let n = 0, by = 0;
        for (const c of s) {
          const v = letters.indexOf(c);
          if (v < 0) return out;
          n |= (v & 31) << by;
          if (v & 32) { by += 5; continue; }
          out.push(n & 1 ? -(n >>> 1) : n >>> 1);
          n = by = 0;
        }
        return out;
      }
      function looked(map, line, column) {
        if (map.sections) {
          let best;
          for (const s of map.sections) if (s.offset.line < line - 1 || s.offset.line === line - 1 && s.offset.column <= column) best = s;
          return best?.map && looked(best.map, line - best.offset.line, best.offset.line === line - 1 ? column - best.offset.column : column);
        }
        let source = 0, l = 0, c = 0, best;
        const lines = String(map.mappings).split(';');
        for (let i = 0; i < Math.min(line, lines.length); i++) {
          let at = 0;
          for (const piece of lines[i].split(',')) {
            const v = numbers(piece);
            if (!v.length) continue;
            at += v[0];
            if (v.length < 4) continue;
            source += v[1]; l += v[2]; c += v[3];
            if (i === line - 1 && (at <= column || !best)) best = { file: map.sources[source], line: l + 1, column: c + 1 };
          }
        }
        return best?.file ? { ...best, root: map.sourceRoot } : null;
      }
      function path(file, base) {
        let s = String(file).replace(/[?#].*$/, '').replace(/^webpack-internal:\/\/\/(\([^)]*\)\/)?/, '').replace(/^(webpack|turbopack|rsc|about):\/\/\/?(\[project\]\/|_N_E\/|[^/]*\/(?=\.\/))?/, '').replace(/^file:\/\//, '').replace(/^\[project\]\//, '');
        try { if (/^https?:/.test(s)) s = decodeURIComponent(new URL(s).pathname); else if (base && !/^\//.test(s)) s = decodeURIComponent(new URL(s, base).pathname); } catch { }
        return s.replace(/^\/@fs\//, '/').replace(/^\.\//, '');
      }
      /// From a place in what the browser runs to the one that somebody wrote.
      async function original(url, line, column) {
        const plain = { file: path(url), line, column };
        if (!/^https?:/.test(url)) return { ...plain, line: null };
        const stop = AbortSignal.timeout(4000);
        try {
          const text = await (await fetch(url, { signal: stop })).text();
          const said = [...text.slice(-4_000_000).matchAll(/\/\/[#@] ?sourceMappingURL=([^\s'"*]+)/g)].pop()?.[1];
          if (!said) return plain;
          let map;
          if (said.startsWith('data:')) {
            const [head, ...rest] = said.split(',');
            map = JSON.parse(/;base64$/.test(head) ? new TextDecoder().decode(Uint8Array.from(atob(rest.join(',')), c => c.charCodeAt(0))) : decodeURIComponent(rest.join(',')));
          } else map = await (await fetch(new URL(said, url), { signal: stop })).json();
          const o = looked(map, line, column - 1);
          return o ? { file: path((o.root ? o.root.replace(/\/?$/, '/') : '') + o.file, url), line: o.line, column: o.column } : plain;
        } catch { return plain; }
      }
    })();
    """#

    /// In the page's own world, the only one that knows what its framework keeps
    /// about a part. The body of a function that is given the `way` to it. All it
    /// gives is the page's word.
    static let source = #"""
    let e = document.documentElement;
    const steps = way.slice(1);
    for (const s of steps) {
      if (!e) break;
      e = s === 'shadow' ? e.shadowRoot : s === 'frame' ? e.contentDocument : e.children[s];
    }
    if (!e || e.nodeType !== 1) return {};
    const out = { names: [] }, add = n => { if (typeof n === 'string' && /^[A-Z][\w.]{1,60}$/.test(n) && out.names.at(-1) !== n && out.names.length < 4) out.names.push(n); };
    const place = (file, line, column) => { if (!out.file && typeof file === 'string' && file) Object.assign(out, { file: file.slice(0, 500), line: +line || null, column: +column || null }); };
    // Written into the page by a build that is meant for this.
    for (let n = e, i = 0; n?.getAttribute && i < 4 && !out.file; n = n.parentElement, i++) {
      for (const a of ['data-v-inspector', 'data-tsd-source', 'data-source-loc', 'data-insp-path', 'data-loc', 'data-astro-source-loc', 'data-inspector-line']) {
        const v = n.getAttribute(a);
        if (!v) continue;
        if (a === 'data-astro-source-loc') { const [l, c] = v.split(':'); place(n.getAttribute('data-astro-source-file'), l, c); }
        else if (a === 'data-inspector-line') place(n.getAttribute('data-inspector-relative-path'), v, n.getAttribute('data-inspector-column'));
        else { const m = /^(.+?):(\d+)(?::(\d+))?(?::[\w-]+)?$/.exec(v); if (m) place(m[1], m[2], m[3]); }
        if (out.file) break;
      }
    }
    for (let n = e, i = 0; n && i < 40 && !out.names.length; n = n.parentElement ?? n.getRootNode?.().host, i++) {
      const key = Object.keys(n).find(k => k.startsWith('__reactFiber$') || k.startsWith('__reactInternalInstance$'));
      if (key) {
        const called = t => typeof t === 'function' ? t.displayName || t.name : t && typeof t === 'object' ? t.displayName || called(t.render ?? t.type) : null;
        const first = n[key];
        for (let f = first, j = 0; f && j < 60; f = f._debugOwner ?? f.return, j++) if (f !== first) add(called(f.type));
        const s = first._debugSource;
        if (s) place(s.fileName, s.lineNumber, s.columnNumber);
        const stack = first._debugStack?.stack;
        if (!out.file && typeof stack === 'string') for (const l of stack.split('\n').slice(0, 30)) {
          const m = /((?:https?|webpack-internal|turbopack|rsc|file):\/\/[^\s()]+?):(\d+):(\d+)\)?$/.exec(l);
          if (!m || /node_modules|\/\.vite\/|jsx-(dev-)?runtime|react-dom|\/react[.@]|react-server-dom/.test(m[1])) continue;
          Object.assign(out, { url: m[1], line: +m[2], column: +m[3] });
          break;
        }
        break;
      }
      const vue = n.__vueParentComponent ?? n.__vue__;
      if (vue) {
        for (let v = vue; v; v = v.parent ?? v.$parent) {
          const t = v.type ?? v.$options ?? {}, file = t.__file;
          add(t.name || t.__name || file?.split('/').pop().replace(/\.vue$/, ''));
          place(file, null, null);
        }
        break;
      }
      const svelte = n.__svelte_meta?.loc;
      if (svelte) { add(svelte.file?.split('/').pop().replace(/\.svelte$/, '')); place(svelte.file, svelte.line + (n.__svelte_meta.parent === undefined ? 1 : 0), svelte.column); break; }
      const angular = window.ng?.getOwningComponent?.(n);
      if (angular) { for (let c = angular, j = 0; c && j < 4; c = window.ng.getOwningComponent(c), j++) add(c.constructor?.name?.replace(/^_+/, '')); break; }
    }
    if (!out.names.length) for (let n = e; n; n = n.parentElement ?? n.getRootNode?.().host) if (n.tagName?.includes('-')) { out.element = n.tagName.toLowerCase(); break; }
    return out;
    """#
}
