// Runs before first paint so a chosen theme never flashes. "auto" follows the system and sets nothing.
try {
  var t = localStorage.getItem("vintage-theme");
  if (t === "light" || t === "dark") document.documentElement.setAttribute("data-theme", t);
} catch (e) {}
