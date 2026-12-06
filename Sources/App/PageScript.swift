import WebKit

enum PageScript {
    /// Injected into the preview: highlights blocks for a line range, selects text on request,
    /// reports clicks/selections back to the editor via the `select` message handler,
    /// and finds text in the page (`mcFind`, `mcFindStep`, `mcFindClear`).
    static let source = #"""
    (() => {
      const lines = el => [+el.dataset.line, +el.dataset.end];
      const tagged = n => (n && (n.nodeType === 1 ? n : n.parentElement))?.closest('[data-line]');
      // A block's own lines stop where its first tagged child starts (e.g. a list item's text vs. its sub-list).
      const own = el => {
        let [s, e] = lines(el);
        for (const k of el.querySelectorAll('[data-line]')) e = Math.min(e, +k.dataset.line);
        return [s, Math.max(e, s + 1)];
      };
      window.mdSync = false;
      window.mdSetSync = on => { window.mdSync = on; if (!on) mdHighlight(-1, -1, false); };
      window.mdHighlight = (s, e, scroll) => {
        document.querySelectorAll('.md-active').forEach(el => el.classList.remove('md-active'));
        const hit = el => { const [a, b] = lines(el); return a < e && b > s; };
        const els = [...document.querySelectorAll('[data-line]')]
          .filter(el => hit(el) && ![...el.querySelectorAll('[data-line]')].some(hit));
        els.forEach(el => el.classList.add('md-active'));
        if (scroll && els.length) {
          const r = els[0].getBoundingClientRect();
          if (r.top < 0 || r.bottom > innerHeight) els[0].scrollIntoView({ block: 'center', behavior: 'smooth' });
        }
      };
      // Plain text of some blocks, whitespace collapsed, with a map back to DOM positions.
      const textIndex = roots => {
        let str = '', map = [], space = true;
        for (const root of roots) {
          const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
          for (let n; (n = w.nextNode());) {
            if (n.parentElement.closest('annotation')) continue; // TeX source hidden inside MathML
            const t = n.nodeValue;
            for (let i = 0; i < t.length; i++) {
              const sp = /\s/.test(t[i]);
              if (sp && space) continue;
              str += sp ? ' ' : t[i]; map.push([n, i]); space = sp;
            }
          }
          if (!space) { str += ' '; map.push(null); space = true; }
        }
        return { str, map };
      };
      const norm = s => s.replace(/\s+/g, ' ').trim();
      const suffixScore = (a, b) => { let k = 0; while (k < a.length && k < b.length && a[a.length - 1 - k] === b[b.length - 1 - k]) k++; return k; };

      // Editor → page: select `text` within the blocks for lines [s, e), choosing the occurrence whose preceding text matches `before`.
      window.mdSelectText = (s, e, text, before) => {
        mdHighlight(-1, -1, false);
        const hit = el => { const [a, b] = lines(el); return a < e && b > s; };
        // Outermost tagged blocks overlapping the lines (their children are covered by the text walk).
        const outermost = el => { const p = el.parentElement.closest('[data-line]'); return !p || !hit(p); };
        const { str, map } = textIndex([...document.querySelectorAll('[data-line]')].filter(el => hit(el) && outermost(el)));
        let best = -1, bestScore = -1;
        for (let i = str.indexOf(text); i >= 0; i = str.indexOf(text, i + 1)) {
          const sc = suffixScore(norm(str.slice(0, i)), before);
          if (sc > bestScore) { best = i; bestScore = sc; }
        }
        if (best < 0) return false;
        const a = map[best], z = map[best + text.length - 1];
        if (!a || !z) return false;
        const r = document.createRange();
        r.setStart(a[0], a[1]); r.setEnd(z[0], z[1] + 1);
        const sel = getSelection(); sel.removeAllRanges(); sel.addRange(r);
        const box = r.getBoundingClientRect();
        if (box.top < 0 || box.bottom > innerHeight) scrollBy({ top: box.top - innerHeight / 3, behavior: 'smooth' });
        return true;
      };

      // Page → editor: report the block, the selected text and the text just before it.
      document.addEventListener('mouseup', ev => {
        if (!window.mdSync || ev.button !== 0 || ev.target.closest('a')) return;
        const sel = getSelection();
        if (!sel.rangeCount) return;
        const range = sel.getRangeAt(0);
        const a = tagged(range.startContainer), b = tagged(range.endContainer);
        if (!a || !b) return;
        const [s1, e1] = own(a), [s2, e2] = own(b);
        const pre = document.createRange();
        pre.setStart(a, 0); pre.setEnd(range.startContainer, range.startOffset);
        const before = pre.toString().replace(/\s+/g, ' ').replace(/^ /, '').slice(-40);
        const text = norm(sel.toString());
        if (text) mdHighlight(-1, -1, false); else mdHighlight(s1, e1, false);
        webkit.messageHandlers.select.postMessage({ start: Math.min(s1, s2), end: Math.max(e1, e2), text, before });
      });

      // Find in page: every match is wrapped in a <mark>; the current one also gets .mc-find-current.
      // Case-insensitive, and any run of whitespace in the query matches any run in the page.
      const findStyle = document.createElement('style');
      findStyle.textContent = `
        article mark.mc-find{background:#fff8c5;color:inherit;border-radius:2px;box-shadow:0 0 0 1px #d4a72c66}
        article mark.mc-find.mc-find-current{background:#ffd33d;box-shadow:0 0 0 2px #bf8700}
        @media (prefers-color-scheme:dark){
          article mark.mc-find{background:#bb800933;box-shadow:0 0 0 1px #bb800966}
          article mark.mc-find.mc-find-current{background:#bb80098c;box-shadow:0 0 0 2px #d29922}
        }
        @media print{article mark.mc-find,article mark.mc-find.mc-find-current{background:none;box-shadow:none}}`;
      (document.head || document.documentElement).appendChild(findStyle);

      const MAX_FINDS = 10000;
      let finds = [], current = -1, capped = false;
      const findResult = () => ({ count: finds.length, index: Math.max(current, 0), capped });
      // Text that isn't searched: TeX/MathML, scripts, inline SVG and the code view's header.
      const unsearchable = el => el.closest('math, svg, script, style, .code-header');

      window.mcFindClear = () => {
        const parents = new Set();
        for (const m of document.querySelectorAll('mark.mc-find')) {
          const p = m.parentNode;
          if (!p) continue;
          while (m.firstChild) p.insertBefore(m.firstChild, m);
          p.removeChild(m);
          parents.add(p);
        }
        parents.forEach(p => p.normalize());
        finds = []; current = -1; capped = false;
      };

      // Wraps characters [a, b) of a text node in a <mark>. Callers go backwards through the
      // document, so splitting a node never moves text that is still to be wrapped.
      const wrapText = (node, a, b) => {
        if (b < node.nodeValue.length) node.splitText(b);
        const target = a > 0 ? node.splitText(a) : node;
        const mark = document.createElement('mark');
        mark.className = 'mc-find';
        target.parentNode.insertBefore(mark, target);
        mark.appendChild(target);
        return mark;
      };

      const focusFind = scroll => {
        document.querySelectorAll('mark.mc-find-current').forEach(m => m.classList.remove('mc-find-current'));
        const marks = finds[current];
        if (!marks) return;
        marks.forEach(m => m.classList.add('mc-find-current'));
        if (!scroll) return;
        for (let d = marks[0].closest('details'); d; d = d.parentElement && d.parentElement.closest('details')) d.open = true;
        const r = marks[0].getBoundingClientRect();
        const offscreen = r.top < 0 || r.bottom > innerHeight;
        marks[0].scrollIntoView({ block: offscreen ? 'center' : 'nearest', inline: 'nearest' });
      };

      // Highlights every match of `query` and makes the first one at or below the top of the window current.
      window.mcFind = (query, scroll) => {
        mcFindClear();
        const q = query.replace(/\s+/g, ' ').trim();
        if (!q) return findResult();
        const pattern = q.split(' ').map(w => w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('\\s+');
        const re = new RegExp(pattern, 'gi');

        // All searchable text, with where each text node starts in it.
        const nodes = [], starts = [], lens = [];
        let str = '';
        const root = document.querySelector('article') || document.body;
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        for (let n; (n = walker.nextNode());) {
          if (unsearchable(n.parentElement)) { if (!str.endsWith('\u0000')) str += '\u0000'; continue; }
          nodes.push(n); starts.push(str.length); lens.push(n.nodeValue.length);
          str += n.nodeValue;
        }

        const hits = [];
        for (let m; (m = re.exec(str));) {
          if (hits.length === MAX_FINDS) { capped = true; break; }
          hits.push([m.index, m.index + m[0].length]);
        }
        // The text node containing position `pos`.
        const nodeAt = pos => {
          let lo = 0, hi = starts.length - 1;
          while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (starts[mid] <= pos) lo = mid; else hi = mid - 1; }
          return lo;
        };
        finds = new Array(hits.length);
        for (let k = hits.length - 1; k >= 0; k--) {
          const [s, e] = hits[k], marks = [];
          for (let i = nodeAt(e - 1); i >= 0 && starts[i] + lens[i] > s; i--) {
            const a = Math.max(s - starts[i], 0), b = Math.min(e - starts[i], lens[i]);
            if (a < b) marks.push(wrapText(nodes[i], a, b));
          }
          finds[k] = marks.reverse();
        }
        finds = finds.filter(marks => marks.length);
        if (finds.length) {
          current = finds.findIndex(marks => marks[0].getBoundingClientRect().bottom >= 0);
          if (current < 0) current = 0;
          focusFind(scroll);
        }
        return findResult();
      };

      window.mcFindStep = delta => {
        if (finds.length) {
          current = (current + delta + finds.length) % finds.length;
          focusFind(true);
        }
        return findResult();
      };
    })();
    """#
}

/// WKUserContentController retains its handlers; this breaks the cycle with the window controller.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
