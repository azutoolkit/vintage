// Vintage client script. No dependencies, no build step. Every page works without it:
// this adds the theme switch, menus that close themselves, the command palette and single-key shortcuts.
(function () {
  "use strict";
  var doc = document, root = doc.documentElement;
  var $ = function (sel, el) { return (el || doc).querySelector(sel); };
  var $$ = function (sel, el) { return Array.prototype.slice.call((el || doc).querySelectorAll(sel)); };
  var mac = /Mac|iPhone|iPad/.test(navigator.platform || "");

  // Controls that only work with this script are rendered hidden.
  $$("[data-open], [data-theme-toggle]").forEach(function (el) { el.hidden = false; });
  $$("[data-mod-k]").forEach(function (el) { el.textContent = mac ? "⌘ K" : "Ctrl K"; });
  $$("[data-mod-enter]").forEach(function (el) { el.textContent = mac ? "⌘ Enter" : "Ctrl Enter"; });

  // A filter applies as soon as it is chosen; its submit button is only needed without this script.
  $$("[data-submit-on-change]").forEach(function (el) {
    el.addEventListener("change", function () { if (el.form) el.form.submit(); });
  });
  $$("[data-hide-with-js]").forEach(function (el) { el.hidden = true; });
  root.classList.add("js");
  function withScript(scope) { $$("[data-with-js]", scope).forEach(function (el) { el.hidden = false; }); }
  withScript(doc);

  // A link to lines outside the diff opens their drawer (and the file it sits in) before the page scrolls there.
  function reveal(id) {
    var target = id && doc.getElementById(id);
    if (!target || !target.matches("details.peek")) return;
    for (var el = target; el; el = el.parentElement) { if (el.tagName === "DETAILS") el.open = true; }
  }
  doc.addEventListener("click", function (event) {
    var link = event.target.closest ? event.target.closest("a[data-peek]") : null;
    if (link) reveal(link.getAttribute("href").slice(1));
  });
  if (/^#peek-\d+$/.test(location.hash)) {
    reveal(location.hash.slice(1));
    var peeked = doc.getElementById(location.hash.slice(1));
    if (peeked) peeked.scrollIntoView({ block: "start" });
  }

  // The checks before approving: a list without JavaScript, tick boxes with it. Ticks are a reading aid kept in
  // this browser per review and revision; what binds is the acknowledgement in the approval form.
  $$("[data-checks]").forEach(function (list) {
    var key = "vintage-checks:" + list.getAttribute("data-checks"), items = $$(".check", list), count = $("[data-checked]", list.parentNode);
    var ticked = [];
    try { ticked = JSON.parse(localStorage.getItem(key) || "[]") || []; } catch (e) {}
    if (!Array.isArray(ticked)) ticked = [];
    function tell() {
      ticked = items.filter(function (item) { return item.classList.contains("done"); }).map(function (item) { return item.id; });
      try { localStorage.setItem(key, JSON.stringify(ticked)); } catch (e) {}
      if (count) { count.textContent = ticked.length + " of " + items.length + " checked"; count.hidden = false; }
    }
    items.forEach(function (item) {
      var mark = $(".mark", item), say = $("[data-say]", item);
      if (!mark || !say) return;
      var box = doc.createElement("input"), label = doc.createElement("label");
      box.type = "checkbox"; box.checked = ticked.indexOf(item.id) >= 0;
      item.classList.toggle("done", box.checked);
      item.replaceChild(label, mark); label.appendChild(box); label.appendChild(say);
      box.addEventListener("change", function () { item.classList.toggle("done", box.checked); tell(); });
    });
    tell();
  });

  // Copy buttons: data-copy names the element whose text goes to the clipboard.
  doc.addEventListener("click", function (event) {
    var button = event.target.closest ? event.target.closest("[data-copy]") : null;
    var source = button && $(button.getAttribute("data-copy"));
    if (!source || !navigator.clipboard) return;
    navigator.clipboard.writeText(source.textContent).then(function () {
      var label = button.textContent;
      button.textContent = "Copied";
      setTimeout(function () { button.textContent = label; }, 1600);
    }, function () {});
  });

  // Theme: auto (follows the system), light, dark.
  var THEMES = ["auto", "light", "dark"];
  function theme() { var t = root.getAttribute("data-theme"); return t === "light" || t === "dark" ? t : "auto"; }
  function showTheme() {
    var t = theme();
    $$("[data-theme-label]").forEach(function (el) { el.textContent = t.charAt(0).toUpperCase() + t.slice(1); });
  }
  function setTheme(t) {
    if (t === "auto") root.removeAttribute("data-theme"); else root.setAttribute("data-theme", t);
    try { if (t === "auto") localStorage.removeItem("vintage-theme"); else localStorage.setItem("vintage-theme", t); } catch (e) {}
    showTheme();
  }
  showTheme();

  // Menus are <details>: close on Escape, on a click outside, and when another opens.
  function closeMenus(except) {
    $$("details[data-menu][open]").forEach(function (d) {
      if (d === except) return;
      // Focus must not stay on a control that is about to be hidden: it would swallow the single-key shortcuts.
      if (d.contains(doc.activeElement)) $("summary", d).focus();
      d.open = false;
    });
  }

  // Dialogs.
  function open(id) {
    var d = doc.getElementById(id);
    if (!d || !d.showModal || d.open) return;
    closeMenus();
    d.showModal();
    if (id === "palette") openPalette();
  }
  $$("dialog.dialog").forEach(function (d) {
    d.addEventListener("click", function (e) { if (e.target === d) d.close(); }); // click on the backdrop
    // The browser returns focus to the opener; when that is gone (a closed menu) focus would stay inside the
    // closed dialog, where a text field makes every later shortcut look like typing.
    d.addEventListener("close", function () { if (d.contains(doc.activeElement)) doc.activeElement.blur(); });
  });

  // Command palette: every element with data-command on the page is a command; pages add their own
  // through hidden links (reviews, repositories). Filtering is a case-insensitive word match.
  var list = doc.getElementById("palette-list"), input = doc.getElementById("palette-q"), empty = doc.getElementById("palette-empty");
  var shown = [], current = 0;
  function commands() {
    var seen = {};
    return $$("[data-command]").filter(function (el) {
      var k = el.getAttribute("data-command");
      if (seen[k]) return false;
      return (seen[k] = true);
    }).map(function (el) {
      return { label: el.getAttribute("data-command"), group: el.getAttribute("data-group") || "Go to", key: el.getAttribute("data-key") || "", note: el.getAttribute("data-note") || "", el: el };
    });
  }
  function render() {
    var words = input.value.toLowerCase().split(/\s+/).filter(Boolean);
    shown = commands().filter(function (c) {
      var hay = (c.label + " " + c.note).toLowerCase();
      return words.every(function (w) { return hay.indexOf(w) !== -1; });
    });
    // What was typed can also be searched for in the code.
    var code = $("[data-search-code]"), typed = input.value.trim();
    if (code && typed.length >= 2) {
      shown.push({ label: 'Search code for "' + typed + '"', group: "Search", key: "", note: "", el: { click: function () {
        location.href = code.getAttribute("href") + "?q=" + encodeURIComponent(typed);
      } } });
    }
    if (current >= shown.length) current = Math.max(0, shown.length - 1);
    list.textContent = "";
    var group = null;
    shown.forEach(function (c, i) {
      if (c.group !== group) {
        group = c.group;
        var h = doc.createElement("div");
        h.className = "palette-group"; h.textContent = group; h.setAttribute("role", "presentation");
        list.appendChild(h);
      }
      var row = doc.createElement("div");
      row.className = "palette-item"; row.id = "palette-item-" + i;
      row.setAttribute("role", "option"); row.setAttribute("aria-selected", i === current ? "true" : "false");
      var label = doc.createElement("span"); label.textContent = c.label; row.appendChild(label);
      if (c.note) { var note = doc.createElement("span"); note.className = "muted"; note.textContent = c.note; row.appendChild(note); }
      if (c.key) {
        var caps = doc.createElement("span"); caps.className = "keycaps";
        c.key.toUpperCase().split(" ").forEach(function (k) { var cap = doc.createElement("kbd"); cap.className = "kbd"; cap.textContent = k; caps.appendChild(cap); });
        row.appendChild(caps);
      }
      row.addEventListener("click", function () { run(i); });
      row.addEventListener("mousemove", function () { if (current !== i) { current = i; mark(); } });
      list.appendChild(row);
    });
    empty.hidden = shown.length > 0;
    input.setAttribute("aria-activedescendant", shown.length ? "palette-item-" + current : "");
  }
  function mark() {
    $$(".palette-item", list).forEach(function (row, i) { row.setAttribute("aria-selected", i === current ? "true" : "false"); });
    input.setAttribute("aria-activedescendant", "palette-item-" + current);
    var row = doc.getElementById("palette-item-" + current);
    if (row && row.scrollIntoView) row.scrollIntoView({ block: "nearest" });
  }
  function run(i) {
    var c = shown[i];
    if (!c) return;
    doc.getElementById("palette").close();
    c.el.click();
  }
  function openPalette() { input.value = ""; current = 0; render(); input.focus(); }
  if (input) {
    input.addEventListener("input", function () { current = 0; render(); });
    input.addEventListener("keydown", function (e) {
      if (e.key === "ArrowDown") { e.preventDefault(); if (shown.length) { current = (current + 1) % shown.length; mark(); } }
      else if (e.key === "ArrowUp") { e.preventDefault(); if (shown.length) { current = (current + shown.length - 1) % shown.length; mark(); } }
      else if (e.key === "Enter") { e.preventDefault(); run(current); }
    });
  }

  // Row navigation: j / k move over [data-row], Enter opens the row's link.
  function rows() { return $$("[data-row]").filter(function (el) { return el.offsetParent !== null; }); }
  function move(step) {
    var all = rows();
    if (!all.length) return;
    var at = all.indexOf(doc.activeElement.closest ? doc.activeElement.closest("[data-row]") : null);
    var next = all[Math.min(all.length - 1, Math.max(0, at + step))] || all[0];
    if (at === -1) next = step > 0 ? all[0] : all[all.length - 1];
    (next.matches("a, button, [tabindex]") ? next : $("a, button", next) || next).focus();
  }

  // The file list marks the file being read.
  var marking = false;
  function markFile() {
    marking = false;
    var at = null;
    $$("#files > .file").forEach(function (file) { if (file.getBoundingClientRect().top <= 130) at = file.id; });
    $$(".file-link").forEach(function (link) {
      if (at && link.getAttribute("href") === "#" + at) link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    });
  }
  if ($(".file-link")) {
    window.addEventListener("scroll", function () { if (!marking) { marking = true; requestAnimationFrame(markFile); } }, { passive: true });
    markFile();
  }

  // Threads. The page lists them in one section; a thread about a line on screen is moved under that line.
  function drop(el) { if (el.parentNode) el.parentNode.removeChild(el); }
  function placeThreads(stay) {
    $$(".thread[data-at]").forEach(function (thread) {
      var at = thread.getAttribute("data-at"), row = at && doc.getElementById(at);
      if (!row || thread.parentElement.classList.contains("thread-slot")) return;
      var slot = doc.createElement("div");
      slot.className = "thread-slot";
      row = row.closest(".diff-row") || row; // in the split view a thread sits under both halves
      row.parentNode.insertBefore(slot, row.nextSibling);
      slot.appendChild(thread);
    });
    applyFolds();
    // A link to a thread arrives before the thread has moved: bring it back into view, opened.
    var named = stay !== true && /^#(thread|draft|batch)-[0-9]+$/.test(location.hash) ? doc.getElementById(location.hash.slice(1)) : null;
    if (named) {
      var file = named.closest("details.file"); if (file) file.open = true;
      var batch = named.closest("details.batch"); if (batch) batch.open = true;
      if (named.matches("details")) named.open = true;
      named.scrollIntoView({ block: "center" });
    }
  }
  // Which threads are folded is remembered for this review while the tab lives, so a live refresh keeps it.
  var foldKey = "vintage:folds:" + location.pathname;
  function folds() { try { return JSON.parse(sessionStorage.getItem(foldKey) || "{}"); } catch (e) { return {}; } }
  function remember(el) {
    if (!el.id) return;
    var kept = folds(); kept[el.id] = el.open;
    try { sessionStorage.setItem(foldKey, JSON.stringify(kept)); } catch (e) {}
  }
  function applyFolds() {
    var kept = folds();
    $$("details[data-fold]").forEach(function (el) { if (el.id in kept) el.open = kept[el.id]; });
  }
  placeThreads();
  window.addEventListener("hashchange", function () { placeThreads(); });
  doc.addEventListener("click", function (e) {
    var all = e.target.closest && e.target.closest("[data-fold-all]");
    if (!all) return;
    var open = all.getAttribute("data-fold-all") === "open";
    $$("details[data-fold]").forEach(function (el) { el.open = open; remember(el); });
  });

  // A click on a line number opens a comment box under that line.
  function closeComposer() { $$(".thread-slot.composing").forEach(drop); }
  function compose(row) {
    var template = doc.getElementById("composer"), file = row.closest("details.file"), pair = row.closest(".diff-row");
    // The old half of an unchanged line has no id of its own: the line is the new half's.
    if (!row.id && pair) row = pair.querySelector(".diff-line[id]") || row;
    var match = /-([LR])(\d+)$/.exec(row.id || "");
    if (!template || !file || !match) return;
    // Between two revisions only the lines of the later one can be commented on.
    if (match[1] === "L" && $("[data-comparing]")) return;
    closeComposer();
    var slot = doc.createElement("div");
    slot.className = "thread-slot composing";
    slot.appendChild(template.content.cloneNode(true));
    var path = file.getAttribute("data-path");
    $('[name="path"]', slot).value = path;
    $('[name="side"]', slot).value = match[1] === "L" ? "old" : "new";
    $('[name="line"]', slot).value = match[2];
    $("[data-where]", slot).textContent = path.split("/").pop() + ":" + match[2] + (match[1] === "L" ? " (removed line)" : "");
    row = pair || row;
    row.parentNode.insertBefore(slot, row.nextSibling);
    $("textarea", slot).focus();
  }
  doc.addEventListener("toggle", function (e) {
    var d = e.target;
    if (d.matches && d.matches("details[data-fold]")) remember(d);
    if (d.open && d.matches && d.matches("details.reply, details.thread-new")) { var box = $("textarea", d); if (box) box.focus(); }
  }, true);

  // Live updates: the server says that something changed, the page asks for itself again and swaps the
  // parts marked data-live. A part someone is typing in is left alone until they are done.
  var live = $("[data-events]");
  function signature(el) { return el.innerHTML.replace(/<input type="hidden"[^>]*>/g, ""); }
  function editing(scope) {
    var active = doc.activeElement;
    if (active && scope.contains(active) && typing(active)) return true;
    return $$("textarea", scope).some(function (box) { return box.value.trim() !== "" && box.value !== box.defaultValue; });
  }
  if (live && window.EventSource && window.fetch && window.DOMParser) {
    var marks = {}, busy = false, again = false, wait = 0;
    $$("[data-live]").forEach(function (el) { marks[el.getAttribute("data-live")] = signature(el); });
    var freshen = function () {
      if (busy) { again = true; return; }
      busy = true;
      var url = new URL(location.href);
      url.searchParams.set("live", "1"); url.hash = "";
      fetch(url, { headers: { Accept: "text/html" }, credentials: "same-origin" })
        .then(function (r) { return r.ok ? r.text() : Promise.reject(); })
        .then(function (html) { swap(new DOMParser().parseFromString(html, "text/html")); })
        .catch(function () {})
        .then(function () { busy = false; if (again) { again = false; freshen(); } });
    };
    var swap = function (fresh) {
      var postponed = false;
      $$("[data-live]").forEach(function (old) {
        var name = old.getAttribute("data-live"), next = fresh.querySelector('[data-live="' + name + '"]');
        if (!next) return;
        var mark = signature(next);
        if (mark === marks[name]) return;
        // Threads that were moved into the diff belong to the threads part.
        var moved = name === "threads" ? $$(".thread-slot:not(.composing)") : [];
        if (editing(old) || moved.some(editing)) { postponed = true; return; }
        moved.forEach(drop);
        var copy = doc.importNode(next, true);
        old.parentNode.replaceChild(copy, old);
        marks[name] = mark;
        withScript(copy);
      });
      placeThreads(true);
      arrived(fresh);
      if (postponed) { clearTimeout(wait); wait = setTimeout(freshen, 4000); }
    };
    // A new revision never replaces the diff someone is reading: a notice offers it.
    var arrived = function (fresh) {
      var next = fresh.querySelector("[data-events]"), note = doc.getElementById("arrived");
      if (!next || !note) return;
      var latest = parseInt(next.getAttribute("data-latest"), 10), had = parseInt(live.getAttribute("data-latest"), 10);
      var shown = parseInt(live.getAttribute("data-shown"), 10), base = live.getAttribute("data-base");
      if (!(latest > had) || !shown) return;
      live.setAttribute("data-latest", String(latest));
      $("[data-text]", note).textContent = "v" + latest + " has arrived. You are reading v" + shown + ".";
      var compare = $("[data-compare]", note), open = $("[data-open]", note);
      compare.textContent = "See v" + shown + " \u2192 v" + latest; compare.href = base + "?from=" + shown + "&rev=" + latest;
      open.textContent = "Open v" + latest; open.href = base + "?rev=" + latest;
      note.hidden = false;
    };
    var source = new EventSource(live.getAttribute("data-events"));
    var soon = 0;
    var look = function () { clearTimeout(soon); soon = setTimeout(freshen, 200); };
    source.addEventListener("changed", look);
    // What changed between the page being written and the stream connecting (or reconnecting) was not
    // announced to this page, so it looks once whenever the stream opens.
    source.addEventListener("open", look);
    window.addEventListener("pagehide", function () { source.close(); });
  }

  doc.addEventListener("click", function (e) {
    var t = e.target.closest ? e.target : e.target.parentElement;
    if (!t) return;
    var number = t.closest(".diff-line > .n");
    if (number && doc.getElementById("composer")) { compose(number.parentElement); return; }
    if (t.closest("[data-cancel]")) { closeComposer(); return; }
    var opener = t.closest("[data-open]");
    if (opener) { open(opener.getAttribute("data-open")); return; }
    if (t.closest("[data-theme-toggle]")) { setTheme(THEMES[(THEMES.indexOf(theme()) + 1) % THEMES.length]); return; }
    closeMenus(t.closest("details[data-menu]"));
  });

  // Shortcuts are single keys and never fire while typing, with a modifier held, or under a dialog.
  var prefix = "", prefixTimer = 0;
  function typing(el) { return !!el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)); }
  doc.addEventListener("keydown", function (e) {
    if ((e.metaKey || e.ctrlKey) && !e.altKey && e.key.toLowerCase() === "k") { e.preventDefault(); open("palette"); return; }
    if (e.key === "Escape") { closeMenus(); if (!e.target.value) closeComposer(); return; }
    // Ctrl or ⌘ with Enter sends the comment being written; after `i`, it sends it as an instruction to the agent.
    if ((e.metaKey || e.ctrlKey) && e.key === "Enter" && e.target.tagName === "TEXTAREA" && e.target.name === "body" && e.target.form) {
      e.preventDefault();
      var sending = e.target.form;
      var by = (sending.dataset.send === "instruct" && sending.querySelector('button[value="instruct"]')) || sending.querySelector('button[type="submit"]');
      if (sending.requestSubmit) sending.requestSubmit(by); else sending.submit();
      return;
    }
    if (e.metaKey || e.ctrlKey || e.altKey || typing(e.target) || $("dialog[open]")) return;
    var key = e.key.length === 1 ? e.key.toLowerCase() : e.key;
    if (prefix) {
      var chord = prefix + " " + key;
      prefix = ""; clearTimeout(prefixTimer);
      var target = $('[data-key="' + chord + '"]');
      if (target) { e.preventDefault(); target.click(); }
      return;
    }
    if (key === "g") { prefix = "g"; prefixTimer = setTimeout(function () { prefix = ""; }, 1200); return; }
    if (e.key === "?") { e.preventDefault(); open("shortcuts"); return; }
    if (key === "]" || key === "[") {
      // Step through the hunks the page marks as the ones to read: the one after, or before, the top of the view.
      var stops = [].slice.call(doc.querySelectorAll("[data-risk]"));
      if (!stops.length) return;
      var line = 72, next = null;
      if (key === "]") { next = stops.filter(function (s) { return s.getBoundingClientRect().top > line + 4; })[0]; }
      else { next = stops.filter(function (s) { return s.getBoundingClientRect().top < line - 4; }).pop(); }
      if (next) {
        e.preventDefault();
        var file = next.closest("details"); if (file) file.open = true;
        next.scrollIntoView({ block: "start" }); next.focus({ preventScroll: true });
        history.replaceState(null, "", "#" + next.id);
      }
      return;
    }
    if (key === "j") { e.preventDefault(); move(1); return; }
    if (key === "k") { e.preventDefault(); move(-1); return; }
    if (key === "i" || key === "c") {
      // Both open the thread form; `i` also makes the instruction to the agent what Ctrl Enter sends.
      var instruct = $('details.thread-new button[value="instruct"]'), start = $("details.thread-new");
      if (key === "i" && !instruct) return;
      if (start) {
        e.preventDefault();
        var form = start.querySelector("form");
        start.open = true; form.dataset.send = key === "i" ? "instruct" : "";
        form.elements.body.focus(); start.scrollIntoView({ block: "nearest" });
        return;
      }
    }
    var single = $('[data-key="' + (key === '"' || key === "\\" ? "" : key) + '"]');
    if (single && !single.disabled && single.getAttribute("aria-disabled") !== "true") { e.preventDefault(); single.click(); }
  });
})();
