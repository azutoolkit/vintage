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

  // A filter applies as soon as it is chosen; its submit button is only needed without this script.
  $$("[data-submit-on-change]").forEach(function (el) {
    el.addEventListener("change", function () { if (el.form) el.form.submit(); });
  });
  $$("[data-hide-with-js]").forEach(function (el) { el.hidden = true; });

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

  doc.addEventListener("click", function (e) {
    var t = e.target.closest ? e.target : e.target.parentElement;
    if (!t) return;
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
    if (e.key === "Escape") { closeMenus(); return; }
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
    var single = $('[data-key="' + (key === '"' || key === "\\" ? "" : key) + '"]');
    if (single && !single.disabled && single.getAttribute("aria-disabled") !== "true") { e.preventDefault(); single.click(); }
  });
})();
