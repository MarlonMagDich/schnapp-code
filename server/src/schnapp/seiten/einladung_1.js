// The code stands only in the address; the server shows the same page for every code.
const $ = (id) => document.getElementById(id);
const roh = location.pathname.split("/").pop().toUpperCase().replace(/[^0-9A-Z]/g, "");

if (/^[2-9A-Z]{8}$/.test(roh)) {
  const code = `${roh.slice(0, 4)}-${roh.slice(4)}`;
  $("code").textContent = code;
  if (navigator.clipboard) {
    $("kopieren").hidden = false;
    $("kopieren").addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(code);
        $("meldung").textContent = "Der Code ist kopiert.";
      } catch {
        $("meldung").textContent = "Kopieren ging nicht. Schreib den Code ab.";
      }
    });
  }
  if (/Android/.test(navigator.userAgent)) {
    // Also out of the browser inside another app, which does not hand links over by itself
    $("app").href = `intent://${location.host}/e/${roh}#Intent;scheme=https;package=com.mmd.schnapp;end`;
    $("oeffnen").hidden = false;
  }
} else {
  $("code").textContent = "Der Link ist nicht vollständig.";
}
if (/Android/.test(navigator.userAgent)) $("ios").hidden = true;
if (/iPhone|iPad/.test(navigator.userAgent)) $("android").hidden = true;
