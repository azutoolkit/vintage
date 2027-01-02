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

  // What is folded away is opened: the element when it folds itself, and everything it sits in.
  function reveal(target) {
    for (var el = target; el; el = el.parentElement) { if (el.tagName === "DETAILS") el.open = true; }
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

  // A form marked data-saves is sent as soon as something in it changes, one after the other, and the page stays. The
  // answer is the page as it is now: its rows (data-kind, by id), its counts and its message are taken over from it.
  var saving = Promise.resolve(), said = $("[data-said]"), saidTimer = 0;
  function tickable(field) { return /^(checkbox|radio)$/.test(field.type); }
  function valueOf(field) { return tickable(field) ? field.checked : field.value; }
  function say(text, error) {
    if (!said) return;
    clearTimeout(saidTimer);
    said.textContent = text; said.classList.toggle("error", !!error);
    if (!error) saidTimer = setTimeout(function () { said.textContent = ""; }, 4000);
  }
  function takeOver(fresh, sent) {
    $$("[data-kind][id]").forEach(function (row) {
      var next = fresh.getElementById(row.id);
      if (!next) return;
      row.setAttribute("data-kind", next.getAttribute("data-kind"));
      $(".repo-state", row).innerHTML = $(".repo-state", next).innerHTML;
      var switches = $$(".switch", next);
      $$(".switch", row).forEach(function (old, n) {
        old.setAttribute("aria-checked", switches[n].getAttribute("aria-checked"));
        old.disabled = switches[n].disabled; old.title = switches[n].title;
      });
      var forms = $$("form[data-saves]", next);
      $$("form[data-saves]", row).forEach(function (form, f) {
        Array.prototype.forEach.call(form.elements, function (field, n) {
          var now = forms[f] && forms[f].elements[n];
          if (!now || now.name !== field.name || !field.name) return;
          // What someone changed after this was sent is theirs: its own save is on its way.
          if (sent.get(field) !== valueOf(field) || (field === doc.activeElement && !tickable(field))) return;
          if (tickable(field)) field.checked = now.checked; else field.value = now.value;
        });
      });
    });
    $$("[data-count]").forEach(function (el) {
      var now = fresh.querySelector('[data-count="' + el.getAttribute("data-count") + '"]');
      if (now) el.textContent = now.textContent;
    });
  }
  function save(form) {
    saving = saving.then(function () {
      var sent = new Map();
      $$("form[data-saves]").forEach(function (f) { Array.prototype.forEach.call(f.elements, function (field) { sent.set(field, valueOf(field)); }); });
      return fetch(form.getAttribute("action"), { method: "POST", body: new URLSearchParams(new FormData(form)), credentials: "same-origin" }).then(function (answer) {
        if (!answer.ok || new URL(answer.url).pathname !== location.pathname) throw new Error("not saved");
        return answer.text();
      }).then(function (text) {
        var fresh = new DOMParser().parseFromString(text, "text/html"), flash = fresh.querySelector("[data-flash]");
        $$("[data-flash]").forEach(function (el) { el.hidden = true; });
        takeOver(fresh, sent);
        say(flash ? flash.textContent : "Saved.", flash && flash.classList.contains("error"));
      });
    }).catch(function () { say("This could not be saved. Reload the page to see what is stored, then try again.", true); });
  }
  $$("form[data-saves]").forEach(function (form) {
    form.addEventListener("change", function () { save(form); });
    form.addEventListener("submit", function (event) { event.preventDefault(); save(form); });
  });

  // A list narrowed by a kind and by name, in the page: data-filter names the list, its rows say data-kind and data-name.
  $$("[data-filter]").forEach(function (tools) {
    var rows = $$("[data-kind]", $(tools.getAttribute("data-filter"))), none = $("[data-filter-empty]");
    function narrow() {
      var kind = $("input[type=radio]:checked", tools).value, words = $("input[type=search]", tools).value.toLowerCase().split(/\s+/).filter(Boolean), left = 0;
      rows.forEach(function (row) {
        var name = row.getAttribute("data-name").toLowerCase();
        row.hidden = !((!kind || row.getAttribute("data-kind") === kind) && words.every(function (w) { return name.indexOf(w) !== -1; }));
        if (!row.hidden) left += 1;
      });
      none.textContent = left ? "" : "No repository matches.";
    }
    tools.addEventListener("input", narrow);
    window.addEventListener("pageshow", narrow);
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
  $$("dialog").forEach(function (d) {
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

  // A review is one page in three parts: overview, diff, activity. The server puts one in front (`?tab=`), and without
  // this script a link to something in another part brings that one to the front (`:target` in the stylesheet).
  // Here parts switch in place, and the address follows so that it can be shared and gone back to.
  var review = $(".review[data-shows]"), PARTS = ["overview", "diff", "activity"];
  function part() { return review ? review.getAttribute("data-shows") : ""; }
  function param(name, from) { return new URL(from || location.href, location.href).searchParams.get(name) || ""; }
  function withPart(address, name) {
    var url = new URL(address, location.href);
    var implied = ["file", "from", "blame", "view"].some(function (key) { return url.searchParams.get(key); }) ? "diff" : "overview";
    if (name === implied) url.searchParams.delete("tab"); else url.searchParams.set("tab", name);
    return url;
  }
  function show(name) {
    if (!review || PARTS.indexOf(name) < 0) return;
    var moved = part() !== name;
    review.setAttribute("data-shows", name);
    root.setAttribute("data-part", name);
    $$("[data-part]", $(".parts")).forEach(function (link) {
      if (link.getAttribute("data-part") === name) link.setAttribute("aria-current", "page"); else link.removeAttribute("aria-current");
    });
    $$("a[data-keep-part]").forEach(function (link) {
      if (!param("from", link.href)) link.href = withPart(link.href, name).href;
    });
    if (name === "diff") placeThreads(); else bringThreadsHome();
    if (moved) {
      // Below the tabs, a part starts at its top; above them nothing moves.
      var tabs = $(".parts"), top = tabs.getBoundingClientRect().top + window.scrollY - 48;
      if (window.scrollY > top) window.scrollTo(0, top);
    }
    markFile();
  }
  // The part an element is read in: a thread about a line on screen under that line, unless the activity was asked for.
  function placeOf(el) {
    var at = el.getAttribute("data-at"), panel = el.closest("[data-panel]");
    if (at && doc.getElementById(at) && param("tab") !== "activity") return "diff";
    if (el.closest(".thread-slot")) return param("tab") === "activity" ? "activity" : "diff";
    return panel ? panel.getAttribute("data-panel") : "";
  }
  // Goes to what the address names after its #: its part to the front, everything around it opened, then scrolled to.
  function arrive() {
    var id = decodeURIComponent(location.hash.slice(1)), el = id && doc.getElementById(id);
    if (!review || !el) return false;
    var name = placeOf(el);
    if (!name) return false;
    show(name);
    var address = withPart(location.href, name);
    if (address.href !== location.href) history.replaceState(history.state, "", address);
    reveal(el);
    el.scrollIntoView({ block: el.matches(".thread, .batch") ? "center" : "start" });
    return true;
  }
  function follow() {
    if (!arrive()) show(PARTS.indexOf(param("tab")) >= 0 ? param("tab") : (withPart(location.href, "diff").searchParams.has("tab") ? "overview" : "diff"));
  }
  // Whether `url` shows the same revisions and files as this page, so that following it needs no new page.
  function samePage(url) {
    if (url.pathname !== location.pathname || url.origin !== location.origin || param("view", url)) return false;
    var same = ["from", "file", "blame"].every(function (key) { return param(key, url) === param(key); });
    var rev = param("rev", url);
    return same && (rev ? rev === review.getAttribute("data-shown") : !param("rev"));
  }
  if (review) {
    doc.addEventListener("click", function (event) {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button) return;
      var link = event.target.closest ? event.target.closest("a[href]") : null;
      if (!link) return;
      var url = new URL(link.href, location.href), id = decodeURIComponent(url.hash.slice(1));
      if (!samePage(url)) return;
      var over = link.closest("dialog");
      if (id && doc.getElementById(id)) {
        event.preventDefault();
        if (over) over.close();
        if (location.hash === "#" + id) arrive(); else location.hash = id;
      } else if (link.hasAttribute("data-part")) {
        event.preventDefault();
        var name = link.getAttribute("data-part"), address = withPart(location.href, name);
        address.hash = "";
        history.pushState(null, "", address);
        show(name);
      }
    });
    window.addEventListener("hashchange", arrive);
    window.addEventListener("popstate", follow);
  }

  // The file list marks the file being read, and the bar says which of the hunks to read it is at.
  var marking = false, reading = "";
  function markFile() {
    marking = false;
    if (review && part() !== "diff") return;
    var at = null;
    $$(".file-stack > .file").forEach(function (file) { if (file.getBoundingClientRect().top <= 130) at = file.id; });
    reading = at || "";
    var word = $(".bar-word"), stops = $$("[data-risk]");
    if (word && stops.length) {
      if (!word.dataset.all) word.dataset.all = word.textContent;
      var passed = stops.filter(function (stop) { return stop.getBoundingClientRect().top <= 140; }).length;
      word.textContent = passed ? passed + " of " + word.dataset.all : word.dataset.all;
    }
    $$(".file-link").forEach(function (link) {
      if (at && link.getAttribute("href") === "#" + at) link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    });
  }
  if ($(".file-link")) {
    window.addEventListener("scroll", function () { if (!marking) { marking = true; requestAnimationFrame(markFile); } }, { passive: true });
  }

  // Files marked as viewed, kept in this browser under the digest of the file's change: one that is the same in the
  // next revision stays viewed, one that changed comes back.
  var viewed = $$("[data-viewed]"), viewedKey = "vintage-viewed:" + location.pathname;
  function seen() {
    try { var kept = JSON.parse(localStorage.getItem(viewedKey) || "[]"); return Array.isArray(kept) ? kept : []; } catch (e) { return []; }
  }
  function tellViewed() {
    var done = 0;
    viewed.forEach(function (label) {
      var on = $("input", label).checked, file = label.closest(".file");
      if (on) done += 1;
      file.classList.toggle("is-viewed", on);
      var link = $('.file-link[href="#' + file.id + '"]');
      if (!link) return;
      link.classList.toggle("is-viewed", on);
      var mark = $(".seen", link);
      if (on && !mark) {
        mark = doc.createElement("span"); mark.className = "seen"; mark.textContent = "Viewed";
        link.appendChild(mark);
      } else if (!on && mark) drop(mark);
    });
    $$("[data-viewed-count]").forEach(function (el) { el.textContent = done + " of " + viewed.length; });
  }
  function markViewed(label, on) {
    var digest = label.getAttribute("data-viewed"), file = label.closest(".file");
    var kept = seen().filter(function (one) { return one !== digest; });
    if (on) kept.push(digest);
    try { localStorage.setItem(viewedKey, JSON.stringify(kept.slice(-500))); } catch (e) {}
    $("input", label).checked = on;
    file.open = !on;
    tellViewed();
  }
  viewed.forEach(function (label) {
    var box = $("input", label), file = label.closest(".file");
    box.checked = seen().indexOf(label.getAttribute("data-viewed")) >= 0;
    if (box.checked) file.open = false;
    box.setAttribute("aria-label", "Viewed " + file.getAttribute("data-path"));
    box.addEventListener("change", function () { markViewed(label, box.checked); });
  });
  if (viewed.length) tellViewed();
  // `v`: the file being read is viewed, on to the next one that is not.
  function viewAndMoveOn() {
    if (!viewed.length) return;
    if (part() !== "diff") show("diff");
    var focused = doc.activeElement.closest ? doc.activeElement.closest(".file") : null;
    var file = focused || doc.getElementById(reading) || viewed[0].closest(".file");
    var at = viewed.map(function (label) { return label.closest(".file"); }).indexOf(file);
    if (at < 0) return;
    var on = !$("input", viewed[at]).checked;
    markViewed(viewed[at], on);
    var left = viewed.slice(at + 1).concat(viewed.slice(0, at)).filter(function (label) { return !$("input", label).checked; });
    var to = on && left.length ? left[0].closest(".file") : file;
    to.scrollIntoView({ block: "start" });
    $("summary", to).focus({ preventScroll: true });
  }

  // The list of files can be put away; the choice is remembered.
  function filesShown() {
    var asked = review && review.getAttribute("data-files");
    return asked ? asked === "open" : !window.matchMedia("(max-width: 820px)").matches;
  }
  function toggleFiles(open, keep) {
    review.setAttribute("data-files", open ? "open" : "closed");
    $$("[data-toggle-files]").forEach(function (button) { button.setAttribute("aria-expanded", open ? "true" : "false"); });
    if (keep) try { localStorage.setItem("vintage-files", open ? "open" : "closed"); } catch (e) {}
  }
  if (review && $("[data-toggle-files]")) {
    var narrow = window.matchMedia("(max-width: 820px)").matches, wanted = "";
    try { wanted = localStorage.getItem("vintage-files") || ""; } catch (e) {}
    toggleFiles(narrow ? false : wanted !== "closed");
    doc.addEventListener("click", function (e) {
      if (!e.target.closest) return;
      if (e.target.closest("[data-toggle-files]")) { if (part() !== "diff") show("diff"); toggleFiles(!filesShown(), !window.matchMedia("(max-width: 820px)").matches); }
      else if (e.target.closest(".file-link") && window.matchMedia("(max-width: 820px)").matches) toggleFiles(false);
    });
  }

  // Steps through the hunks the page marks as the ones to read: the one after, or before, the top of the view.
  function step(by) {
    var stops = $$("[data-risk]");
    if (!stops.length) return false;
    var from = part() === "diff" || !review;
    if (!from) show("diff");
    var line = 104, next = null;
    if (!from) next = stops[0];
    else if (by > 0) next = stops.filter(function (s) { return top(s) > line + 4; })[0];
    else next = stops.filter(function (s) { return top(s) < line - 4; }).pop();
    if (next) {
      reveal(next);
      next.scrollIntoView({ block: "start" }); next.focus({ preventScroll: true });
      history.replaceState(null, "", "#" + next.id);
      if (review) history.replaceState(null, "", withPart(location.href, "diff"));
    }
    return true;
  }
  // A hunk in a folded file has no place of its own: its file's stands for it.
  function top(el) {
    var file = el.closest("details.file");
    return (file && !file.open ? file : el).getBoundingClientRect().top;
  }

  // Threads. The page lists them in one section; a thread about a line on screen is moved under that line.
  function drop(el) { if (el.parentNode) el.parentNode.removeChild(el); }
  // It goes back to its place in the list, which a marker keeps, when another part comes to the front.
  function bringThreadsHome() {
    $$(".thread-slot:not(.composing)").forEach(function (slot) {
      var thread = $(".thread", slot), home = thread && $('[data-home="' + thread.id + '"]');
      if (home) home.parentNode.replaceChild(thread, home);
      drop(slot);
    });
  }
  function placeThreads() {
    if (part() !== "diff") { applyFolds(); return; }
    $$(".thread[data-at]").forEach(function (thread) {
      var at = thread.getAttribute("data-at"), row = at && doc.getElementById(at);
      if (!row || thread.parentElement.classList.contains("thread-slot")) return;
      var home = doc.createElement("span");
      home.hidden = true; home.setAttribute("data-home", thread.id);
      thread.parentNode.insertBefore(home, thread);
      var slot = doc.createElement("div");
      slot.className = "thread-slot";
      row = row.closest(".diff-row") || row; // in the split view a thread sits under both halves
      row.parentNode.insertBefore(slot, row.nextSibling);
      slot.appendChild(thread);
    });
    applyFolds();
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
  if (review) { if (!arrive()) show(part()); }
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
        var picked = $$("input[type=radio]:checked", old).map(function (radio) { return radio.id; });
        var copy = doc.importNode(next, true);
        old.parentNode.replaceChild(copy, old);
        picked.forEach(function (id) { var radio = id && doc.getElementById(id); if (radio) radio.checked = true; });
        marks[name] = mark;
        withScript(copy);
      });
      placeThreads();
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
    var stepper = t.closest("[data-step]");
    if (stepper) { step(parseInt(stepper.getAttribute("data-step"), 10)); return; }
    var opener = t.closest("[data-open]");
    if (opener) { open(opener.getAttribute("data-open")); return; }
    if (t.closest("[data-theme-toggle]")) { setTheme(THEMES[(THEMES.indexOf(theme()) + 1) % THEMES.length]); return; }
    closeMenus(t.closest("details[data-menu]"));
  });

  // Shortcuts are single keys and never fire while typing, with a modifier held, or under a dialog.
  var prefix = "", prefixTimer = 0;
  function typing(el) { return !!el && (el.isContentEditable || /^(TEXTAREA|SELECT)$/.test(el.tagName) || (el.tagName === "INPUT" && !/^(checkbox|radio)$/.test(el.type))); }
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
    if (e.key === "d" && !e.metaKey && !e.ctrlKey && !e.altKey && $("#drawer[open]")) { e.preventDefault(); $("#drawer").close(); return; }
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
      if (step(key === "]" ? 1 : -1)) e.preventDefault();
      return;
    }
    if (key === "v" && viewed.length) { e.preventDefault(); viewAndMoveOn(); return; }
    if (key === "j") { e.preventDefault(); move(1); return; }
    if (key === "k") { e.preventDefault(); move(-1); return; }
    if (key === "i" || key === "c") {
      // Both open the thread form; `i` also makes the instruction to the agent what Ctrl Enter sends.
      var instruct = $('details.thread-new button[value="instruct"]'), start = $("details.thread-new");
      if (key === "i" && !instruct) return;
      if (start) {
        e.preventDefault();
        if (review) show("activity");
        var form = start.querySelector("form");
        start.open = true; form.dataset.send = key === "i" ? "instruct" : "";
        form.elements.body.focus(); start.scrollIntoView({ block: "nearest" });
        return;
      }
    }
    var single = $('[data-key="' + (key === '"' || key === "\\" ? "" : key) + '"]');
    if (single && !single.disabled && single.getAttribute("aria-disabled") !== "true") {
      e.preventDefault();
      // A form that still wants something (the acknowledgement of a mismatch) is shown, not sent.
      var ask = single.form && $$("input", single.form).filter(function (box) { return !box.checkValidity(); })[0];
      if (ask && review) { show(placeOf(ask)); ask.scrollIntoView({ block: "center" }); ask.focus(); } else single.click();
    }
  });
})();
