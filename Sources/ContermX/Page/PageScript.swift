/// What runs in a page: what reads and uses it, and what listens to its console.
enum PageScript {
    /// In a world of its own, where the page can't get at it. A part of the page
    /// keeps its number as long as it is there, and no other ever has it: `from`
    /// is told the last one that was given in the pages before.
    static let hand = #"""
    window.cxPage ??= (() => {
      const refs = new Map(), numbers = new WeakMap();
      let last = 0, touched = performance.now();
      new MutationObserver(() => { touched = performance.now() })
        .observe(document, { subtree: true, childList: true, attributes: true, characterData: true });

      const number = e => {
        let n = numbers.get(e);
        if (!n) { n = 'e' + ++last; numbers.set(e, n); refs.set(n, new WeakRef(e)); }
        return n;
      };
      const clean = s => (s || '').replace(/\s+/g, ' ').trim();
      const cut = (s, n = 100) => s.length > n ? s.slice(0, n - 1) + '…' : s;
      const tag = e => e.tagName.toLowerCase();

      // MARK: What a part is

      const roles = new Set(['button', 'link', 'checkbox', 'radio', 'switch', 'tab', 'menuitem', 'menuitemcheckbox', 'menuitemradio',
        'option', 'combobox', 'textbox', 'searchbox', 'slider', 'spinbutton', 'treeitem']);
      const kind = (e, style) => {
        const t = tag(e), r = e.getAttribute('role');
        if (t === 'input') {
          switch (e.type) {
            case 'hidden': return null;
            case 'checkbox': return r === 'switch' ? r : 'checkbox';
            case 'radio': return 'radio';
            case 'submit': case 'button': case 'reset': case 'image': return 'button';
            case 'range': return 'slider';
            case 'file': return 'file';
            default: return 'field';
          }
        }
        if (t === 'textarea') return 'field';
        if (t === 'select') return 'list';
        if (e.isContentEditable && !e.parentElement?.isContentEditable) return 'field';
        if (r && roles.has(r)) return r === 'textbox' || r === 'searchbox' ? 'field' : r;
        if (t === 'a') return e.hasAttribute('href') ? 'link' : null;
        if (t === 'button' || t === 'summary') return 'button';
        if (t === 'video' || t === 'audio') return t;
        if (e.hasAttribute('onclick')) return 'button';
        // Frameworks listen elsewhere, and only the pointer tells.
        if (style?.cursor === 'pointer' && t !== 'label' && e.parentElement && getComputedStyle(e.parentElement).cursor !== 'pointer') return 'button';
        return null;
      };
      const name = e => {
        const by = e.getAttribute('aria-labelledby');
        if (by) {
          const s = clean(by.split(/\s+/).map(i => e.ownerDocument.getElementById(i)?.textContent || '').join(' '));
          if (s) return s;
        }
        const own = clean(e.getAttribute('aria-label'));
        if (own) return own;
        if (e.labels?.length) {
          const s = clean([...e.labels].map(l => l.textContent).join(' '));
          if (s) return s;
        }
        const t = tag(e);
        if (t === 'input' && /^(submit|button|reset)$/.test(e.type)) return clean(e.value) || e.type;
        if (t === 'input' || t === 'textarea' || t === 'select') return clean(e.placeholder || e.title || e.name || e.alt);
        if (e.isContentEditable) return clean(e.getAttribute('placeholder') || e.dataset.placeholder || e.title);
        return clean(e.innerText) || clean(e.title) || clean([...e.querySelectorAll('img[alt], svg title')].map(i => i.alt ?? i.textContent).join(' '));
      };
      const value = e => {
        const t = tag(e);
        if (t === 'select') return [...e.selectedOptions].map(o => clean(o.label)).join(', ');
        if (t === 'input' && e.type === 'password') return e.value ? '•••' : '';
        if (t === 'input' || t === 'textarea') return e.value;
        return e.isContentEditable ? clean(e.innerText) : null;
      };
      const active = () => {
        let a = document.activeElement;
        while (a?.shadowRoot?.activeElement) a = a.shadowRoot.activeElement;
        return a === document.body ? null : a;
      };
      const described = (e, k) => {
        const said = name(e), more = [], t = tag(e);
        let s = `[${number(e)} ${k}` + (said ? ` "${cut(said)}"` : '');
        if (k === 'field' || k === 'list' || k === 'slider') { const v = value(e); if (v) s += ` = "${cut(v, 200)}"`; }
        if (k === 'link' && e.href) {
          const u = new URL(e.href, document.baseURI);
          s += ' → ' + cut(u.protocol === location.protocol && u.host === location.host ? u.pathname + u.search + u.hash : u.href, 160);
        }
        if (k === 'field' && t === 'input' && !['text', 'search'].includes(e.type)) more.push(e.type);
        if (e.checked || e.getAttribute('aria-checked') === 'true') more.push('checked');
        if (e.getAttribute('aria-selected') === 'true' || e.hasAttribute('aria-current') && e.getAttribute('aria-current') !== 'false') more.push('selected');
        if (e.getAttribute('aria-expanded')) more.push(e.getAttribute('aria-expanded') === 'true' ? 'open' : 'closed');
        if (e.disabled || e.getAttribute('aria-disabled') === 'true') more.push('disabled');
        if (e.required) more.push('required');
        if (e.getAttribute('aria-invalid') === 'true') more.push('invalid');
        if (k === 'list') more.push('of ' + cut([...e.options].map(o => clean(o.label)).join(' | '), 300));
        if (e === active()) more.push('has the cursor');
        return s + (more.length ? ` (${more.join(', ')})` : '') + ']';
      };

      // MARK: Reading

      const silent = new Set(['script', 'style', 'noscript', 'template', 'head', 'link', 'meta', 'datalist']);
      const inside = e => e.shadowRoot ? e.shadowRoot.childNodes
        : tag(e) === 'slot' && e.assignedNodes().length ? e.assignedNodes() : e.childNodes;
      const outline = root => {
        const lines = [];
        let line = '', lead = '', flat = 0;
        const flush = () => {
          if (flat) { line += ' '; return; }
          const s = clean(line);
          if (s) { lines.push(lead + s); lead = ''; }
          line = '';
        };
        const walk = n => {
          if (n.nodeType === 3) { line += n.data; return; }
          if (n.nodeType !== 1) return;
          const e = n, t = tag(e);
          if (silent.has(t)) return;
          const style = getComputedStyle(e);
          if (style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return;
          if (e.getAttribute('aria-hidden') === 'true') return;
          if (t === 'br') { flush(); return; }
          if (t === 'label' && e.control) {
            // Its text is what the control is called.
            if (e.contains(e.control)) walk(e.control);
            return;
          }
          const k = kind(e, style);
          const isBlock = !/^(inline|contents|none|table-cell)/.test(style.display);
          if (k) {
            if (isBlock) flush();
            line += ' ' + described(e, k) + ' ';
            // A whole card can be a link: what it says is worth more than its beginning.
            if (['link', 'button'].includes(k) && name(e).length > 100) for (const c of inside(e)) walk(c);
            if (isBlock) flush();
            return;
          }
          if (t === 'img' || t === 'svg' || t === 'canvas') {
            const s = clean(e.alt || e.getAttribute('aria-label') || (t === 'svg' ? e.querySelector('title')?.textContent : ''));
            if (s) line += ` [${t === 'canvas' ? 'drawing' : 'image'} "${cut(s)}"] `;
            return;
          }
          if (t === 'iframe') {
            flush();
            let body;
            try { body = e.contentDocument?.body; } catch { }
            if (body) { lines.push(`Frame ${cut(clean(e.title) || e.src || '', 160)}`.trim()); walk(body); flush(); }
            else lines.push(`[frame ${cut(e.src, 160)}, whose content can't be read]`);
            return;
          }
          if (t === 'pre') {
            flush();
            for (const l of e.innerText.replace(/\n+$/, '').split('\n')) lines.push('    ' + l);
            return;
          }
          if (style.display === 'table-cell') {
            if (clean(line)) line += ' | ';
            flat++;
            for (const c of inside(e)) walk(c);
            flat--;
            return;
          }
          if (isBlock) flush();
          const h = /^h([1-6])$/.exec(t)?.[1] || e.getAttribute('role') === 'heading' && (e.getAttribute('aria-level') || 2);
          const r = e.getAttribute('role');
          if (h) lead = '#'.repeat(h) + ' ';
          else if (t === 'li') lead = tag(e.parentElement) === 'ol' ? `${e.value || [...e.parentElement.children].indexOf(e) + (e.parentElement.start || 1)}. ` : '- ';
          else if (r === 'alert') lead = 'Alert: ';
          else if (t === 'dialog' || r === 'dialog' || r === 'alertdialog') lines.push('Dialog ' + (name(e).length <= 100 ? `"${name(e)}"` : ''));
          for (const c of inside(e)) walk(c);
          if (isBlock) flush();
        };
        if (root.nodeType === 9) root = root.body ?? root.documentElement;
        if (root) walk(root);
        flat = 0;
        flush();
        return lines;
      };

      // MARK: Finding

      const every = function* (root) {
        for (const e of root.querySelectorAll('*')) {
          yield e;
          if (e.shadowRoot) yield* every(e.shadowRoot);
          if (tag(e) === 'iframe') { let d; try { d = e.contentDocument; } catch { } if (d) yield* every(d); }
        }
      };
      const isShown = e => {
        const s = getComputedStyle(e);
        return s.visibility !== 'hidden' && s.display !== 'none' && e.getClientRects().length > 0;
      };
      const one = (all, part) => {
        // What contains another of them is meant by nobody.
        const inner = all.filter(e => !all.some(o => o !== e && e.contains(o)));
        if (inner.length < 2) return inner[0];
        throw `“${part}” is ${inner.length} things: ` + inner.slice(0, 6).map(e => described(e, kind(e) || tag(e))).join(' ') + (inner.length > 6 ? ' …' : '') + '; use the number of one';
      };
      const find = part => {
        part = String(part ?? '').trim().replace(/^\[?(e\d+)\]?$/, '$1');
        if (!part) throw 'name a part of the page';
        if (/^e\d+$/.test(part)) {
          const e = refs.get(part)?.deref();
          if (!e?.isConnected) throw `${part} is not on the page any more; read it again`;
          return e;
        }
        const want = part.toLowerCase(), controls = [];
        for (const e of every(document)) if (kind(e, getComputedStyle(e)) && isShown(e)) controls.push([e, name(e).toLowerCase()]);
        const same = one(controls.filter(c => c[1] === want).map(c => c[0]), part);
        if (same) return same;
        // Only what can't be a word that is on the page.
        if (/[.#\[\]>:=]/.test(part)) {
          let all;
          try { all = [...document.querySelectorAll(part)]; } catch { }
          if (all?.length) return one(all, part);
        }
        const like = one(controls.filter(c => c[1].includes(want)).map(c => c[0]), part);
        if (like) return like;
        const said = [];
        for (const e of every(document)) if (!silent.has(tag(e)) && isShown(e) && clean(e.innerText).toLowerCase() === want) said.push(e);
        let e = one(said, part);
        if (!e) try { e = document.querySelector(part); } catch { }
        if (!e) throw `there is no “${part}” on the page`;
        return e;
      };
      const where = e => {
        const r = e.getBoundingClientRect();
        let x = r.x, y = r.y;
        for (let w = e.ownerDocument.defaultView; w !== window && w?.frameElement; w = w.parent) {
          const f = w.frameElement.getBoundingClientRect();
          x += f.x; y += f.y;
        }
        return { x, y, width: r.width, height: r.height };
      };

      // MARK: Using

      const show = e => e.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
      const canBeUsed = e => {
        if (e.disabled || e.getAttribute('aria-disabled') === 'true') throw `${described(e, kind(e) || tag(e))} can't be used now`;
        show(e);
        const r = [...e.getClientRects()].find(r => r.width > 0 && r.height > 0);
        if (!r) throw `${described(e, kind(e) || tag(e))} can't be seen`;
        const x = r.x + r.width / 2, y = r.y + r.height / 2;
        let over = e.ownerDocument.elementFromPoint(x, y);
        while (over?.shadowRoot) { const o = over.shadowRoot.elementFromPoint(x, y); if (!o || o === over) break; over = o; }
        const holds = (a, b) => { for (let n = b; n; n = n.parentNode ?? n.host) if (n === a) return true; return false; };
        if (over && !holds(e, over) && !holds(over, e) && ![...e.labels ?? []].some(l => holds(l, over))) {
          const lid = [...(function* () { for (let n = over; n && n.nodeType === 1; n = n.parentElement) yield n; })()].find(n => kind(n) || n.id || tag(n) === 'dialog') ?? over;
          throw `${described(e, kind(e) || tag(e))} is covered by ${described(lid, kind(lid) || tag(lid))}`;
        }
        return { x, y };
      };
      const click = e => {
        const at = canBeUsed(e), o = { bubbles: true, cancelable: true, composed: true, view: e.ownerDocument.defaultView, clientX: at.x, clientY: at.y, detail: 1 };
        const send = (type, more) => e.dispatchEvent(new (type.startsWith('pointer') ? PointerEvent : MouseEvent)(type, { ...o, ...more }));
        const pointer = { pointerId: 1, pointerType: 'mouse', isPrimary: true };
        for (const t of ['over', 'enter', 'move']) { send('pointer' + t, pointer); send('mouse' + t); }
        send('pointerdown', { ...pointer, buttons: 1 });
        if (send('mousedown', { buttons: 1 })) (e.closest('button, input, select, textarea, a[href], [tabindex], [contenteditable]') ?? e).focus?.({ preventScroll: true });
        send('pointerup', pointer);
        send('mouseup');
        e.click ? e.click() : send('click');
      };
      const heard = (e, data) => e.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, data, inputType: 'insertText' }));
      const changed = e => e.dispatchEvent(new Event('change', { bubbles: true }));
      const fill = (e, text) => {
        const t = tag(e);
        if (t === 'label' && e.control) return fill(e.control, text);
        if (t === 'input' && ['checkbox', 'radio'].includes(e.type)) {
          const on = !/^(off|no|false|0|)$/i.test(text.trim());
          if (e.checked !== on) click(e);
          return;
        }
        if (t === 'input' && e.type === 'file') throw 'a file can only be chosen by the user';
        if (t === 'select') {
          canBeUsed(e);
          const want = clean(text).toLowerCase(), all = [...e.options];
          const o = all.find(o => clean(o.label).toLowerCase() === want) ?? all.find(o => o.value.toLowerCase() === want) ?? all.find(o => clean(o.label).toLowerCase().includes(want));
          if (!o) throw `there is no “${text}” to choose; there are ${cut(all.map(o => clean(o.label)).join(', '), 400)}`;
          e.focus();
          e.value = o.value;
          heard(e); changed(e);
          return;
        }
        if (t === 'input' || t === 'textarea') {
          canBeUsed(e);
          if (e.readOnly) throw `${described(e, 'field')} can only be read`;
          e.focus({ preventScroll: true });
          e.value = text;
          if (e.value !== text && t === 'input' && text) throw `it takes no “${cut(text)}”: it is for ${e.type}`;
          heard(e, text); changed(e);
          return;
        }
        if (e.isContentEditable) {
          canBeUsed(e);
          e.focus({ preventScroll: true });
          const d = e.ownerDocument;
          d.getSelection().selectAllChildren(e);
          d.execCommand('insertText', false, text);
          return;
        }
        const field = [...e.querySelectorAll('input, textarea, select, [contenteditable=""], [contenteditable="true"]')].filter(isShown);
        if (field.length === 1) return fill(field[0], text);
        throw `${described(e, kind(e) || t)} is nothing to write in`;
      };

      const keys = {
        enter: ['Enter', 'Enter', 13], return: ['Enter', 'Enter', 13], tab: ['Tab', 'Tab', 9], esc: ['Escape', 'Escape', 27], escape: ['Escape', 'Escape', 27],
        space: [' ', 'Space', 32], backspace: ['Backspace', 'Backspace', 8], delete: ['Delete', 'Delete', 46],
        up: ['ArrowUp', 'ArrowUp', 38], down: ['ArrowDown', 'ArrowDown', 40], left: ['ArrowLeft', 'ArrowLeft', 37], right: ['ArrowRight', 'ArrowRight', 39],
        home: ['Home', 'Home', 36], end: ['End', 'End', 35], pageup: ['PageUp', 'PageUp', 33], pagedown: ['PageDown', 'PageDown', 34],
      };
      const press = (e, said) => {
        const parts = said === '+' ? ['+'] : said.split(/[+](?=.)/), last = parts.pop(), mods = new Set(parts.map(m => m.toLowerCase()));
        for (const m of mods) if (!['cmd', 'ctrl', 'opt', 'alt', 'shift'].includes(m)) throw `there is no key ${m}`;
        const known = keys[last.toLowerCase()];
        if (!known && [...last].length !== 1) throw `there is no key ${last}; there are ${Object.keys(keys).join(', ')} and each letter`;
        const [key, code, keyCode] = known ?? [last, /[a-z]/i.test(last) ? 'Key' + last.toUpperCase() : /\d/.test(last) ? 'Digit' + last : '', last.toUpperCase().charCodeAt(0)];
        const o = { key, code, keyCode, which: keyCode, bubbles: true, cancelable: true, composed: true,
          metaKey: mods.has('cmd'), ctrlKey: mods.has('ctrl'), altKey: mods.has('opt') || mods.has('alt'), shiftKey: mods.has('shift') };
        const t = tag(e), d = e.ownerDocument, isText = t === 'textarea' || e.isContentEditable || t === 'input' && !['checkbox', 'radio', 'button', 'submit', 'reset', 'range', 'file'].includes(e.type);
        const goesOn = e.dispatchEvent(new KeyboardEvent('keydown', o));
        // A made event does nothing by itself; the browser would have.
        if (goesOn && !o.ctrlKey && !o.altKey) {
          if (o.metaKey) { if (key.toLowerCase() === 'a') d.execCommand('selectAll'); }
          else if (key === 'Enter') {
            if (t === 'textarea' || e.isContentEditable) d.execCommand('insertText', false, '\n');
            else if (t === 'input' && isText) { changed(e); e.form?.requestSubmit(); }
            else e.click?.();
          } else if (key === 'Tab') {
            const all = [...d.querySelectorAll('a[href], button, input, select, textarea, [tabindex], [contenteditable=""], [contenteditable="true"]')]
              .filter(n => n.tabIndex >= 0 && !n.disabled && isShown(n));
            const i = all.indexOf(e);
            (all[(i + (o.shiftKey ? -1 : 1) + all.length) % all.length] ?? all[0])?.focus();
          } else if (key === 'Backspace') d.execCommand('delete');
          else if (key === 'Delete') d.execCommand('forwardDelete');
          else if (isText && [...key].length === 1) d.execCommand('insertText', false, key);
          else if (key === ' ' && e !== d.body) e.click?.();
          else if (t === 'select' && /^Arrow(Up|Down)$/.test(key)) {
            const i = e.selectedIndex + (key === 'ArrowDown' ? 1 : -1);
            if (i >= 0 && i < e.options.length) { e.selectedIndex = i; heard(e); changed(e); }
          } else if (!isText) {
            const page = innerHeight * 0.9;
            const by = { ArrowDown: 60, ArrowUp: -60, PageDown: page, PageUp: -page, ' ': page, Home: -1e9, End: 1e9 }[key];
            if (by) scrollBy({ top: by, behavior: 'instant' });
          }
        }
        e.dispatchEvent(new KeyboardEvent('keyup', o));
      };

      const act = step => {
        const e = step.part != null ? find(step.part) : null;
        switch (step.do) {
          case 'click': click(e ?? find(step.part)); break;
          case 'fill': {
            const f = e ?? find(step.part);
            fill(f, String(step.text ?? ''));
            if (step.enter) press(tag(f) === 'label' && f.control || f, 'enter');
            break;
          }
          case 'press': {
            if (e) { show(e); e.focus?.({ preventScroll: true }); }
            if (!step.key) throw 'name a key';
            press(e ?? active() ?? document.body, String(step.key));
            break;
          }
          case 'scroll': {
            if (e) { show(e); break; }
            const far = innerHeight * 0.85, to = step.to ?? 'down';
            if (to === 'top' || to === 'bottom') scrollTo({ top: to === 'top' ? 0 : document.documentElement.scrollHeight, behavior: 'instant' });
            else scrollBy({ top: to === 'up' ? -far : far, behavior: 'instant' });
            return { said: `At ${Math.round(scrollY)} of ${Math.max(0, document.documentElement.scrollHeight - innerHeight)}` };
          }
          default: throw `there is no “${step.do}”; there are click, fill, press, scroll, answer, back, forward and wait`;
        }
        return e?.isConnected ? { at: where(e) } : {};
      };

      /// What goes wrong is an answer too.
      const guarded = f => (...a) => { try { return f(...a) ?? {}; } catch (e) { return { problem: typeof e === 'string' ? e : String(e?.message ?? e) }; } };
      return {
        from: n => { last = Math.max(last, n); },
        last: () => last,
        quiet: () => performance.now() - touched,
        read: guarded(part => {
          const root = part ? find(part) : document;
          return { lines: root !== document && kind(root) && name(root).length <= 100 ? [described(root, kind(root))] : outline(root).slice(0, 20000), last };
        }),
        act: guarded(step => ({ ...act(step), last })),
        where: guarded(part => { const e = find(part); show(e); return { at: where(e) }; }),
        height: () => document.documentElement.scrollHeight,
        has: guarded(want => {
          const s = clean(document.body?.innerText).toLowerCase();
          return { text: want.text == null || s.includes(clean(want.text).toLowerCase()), gone: want.gone == null || !s.includes(clean(want.gone).toLowerCase()) };
        }),
      };
    })();
    """#

    /// In the page's own world, since that is where its console is. What it says
    /// is only the page's word.
    static let ear = #"""
    (() => {
      const to = window.webkit?.messageHandlers?.contermLog;
      if (!to) return;
      const post = m => { try { to.postMessage(m); } catch { } };
      const text = v => {
        if (typeof v === 'string') return v;
        if (v instanceof Error) return `${v.name}: ${v.message}`;
        if (v instanceof Element) return `<${v.tagName.toLowerCase()}>`;
        try { return JSON.stringify(v) ?? String(v); } catch { return String(v); }
      };
      const line = a => {
        if (typeof a[0] === 'string' && a[0].includes('%')) {
          let i = 1;
          const s = a[0].replace(/%([sdifoOc%])/g, (m, c) => c === '%' ? '%' : i >= a.length ? m : c === 'c' ? (i++, '') : text(a[i++]));
          a = [s, ...a.slice(i)];
        }
        return a.map(text).join(' ').slice(0, 2000);
      };
      for (const kind of ['debug', 'log', 'info', 'warn', 'error']) {
        const own = console[kind];
        console[kind] = function (...a) { post({ kind, text: line(a) }); return own.apply(this, a); };
      }
      addEventListener('error', e => {
        const n = e.target;
        if (n && n !== window) { const u = n.src || n.href; if (u) post({ kind: 'failed', text: `couldn't load ${n.tagName.toLowerCase()} ${u}`, url: String(u) }); }
        else post({ kind: 'error', text: `${e.message}${e.filename && e.filename !== 'undefined' ? ` (${e.filename}:${e.lineno})` : ''}`.slice(0, 2000) });
      }, true);
      addEventListener('unhandledrejection', e => post({ kind: 'error', text: ('unhandled: ' + text(e.reason)).slice(0, 2000) }));
      const full = u => { try { return new URL(u, document.baseURI).href; } catch { return String(u); } };
      const over = (method, url, status, why) => {
        post({ kind: 'end' });
        if (why || status >= 400) post({ kind: 'failed', text: `${method} ${url} ${why ?? 'gave ' + status}`.slice(0, 1000), url });
      };
      const own = window.fetch;
      window.fetch = function (what, o) {
        const url = full(what?.url ?? what), method = (o?.method ?? what?.method ?? 'GET').toUpperCase();
        post({ kind: 'begin' });
        return own.apply(this, arguments).then(
          r => { over(method, url, r.status); return r; },
          e => { over(method, url, 0, e?.name === 'AbortError' ? undefined : 'failed: ' + (e?.message ?? e)); throw e; });
      };
      const X = XMLHttpRequest.prototype, open = X.open, send = X.send, about = new WeakMap();
      X.open = function (m, u) { about.set(this, [String(m).toUpperCase(), full(u)]); return open.apply(this, arguments); };
      X.send = function () {
        const [m, u] = about.get(this) ?? ['GET', ''];
        let gone = false;
        post({ kind: 'begin' });
        this.addEventListener('abort', () => { gone = true; });
        this.addEventListener('loadend', () => over(m, u, this.status, this.status === 0 && !gone ? 'failed' : undefined));
        try { return send.apply(this, arguments); } catch (e) { post({ kind: 'end' }); throw e; }
      };
    })();
    """#
}
