// Identifiers of the Firebase web app, not secrets
const FIREBASE = {
  apiKey: 'AIzaSyCT6rw1CwnIoYLVOz_X7CReFtRzPzQcRVg',
  authDomain: 'schnapp-1.firebaseapp.com',
  projectId: 'schnapp-1',
  appId: '1:1030680540182:web:d7a3565bc9571d80277137',
};
const SDK = 'https://www.gstatic.com/firebasejs/13.5.1';
const NETZ = 'Keine Verbindung. Prüfe dein Netz und versuch es noch einmal.';
const TEXTE = {
  'auth/invalid-credential': 'E-Mail-Adresse oder Passwort stimmt nicht.',
  'auth/wrong-password': 'E-Mail-Adresse oder Passwort stimmt nicht.',
  'auth/user-not-found': 'E-Mail-Adresse oder Passwort stimmt nicht.',
  'auth/invalid-email': 'Diese E-Mail-Adresse ist nicht gültig.',
  'auth/missing-email': 'Trag zuerst deine E-Mail-Adresse ein.',
  'auth/missing-password': 'Trag dein Passwort ein.',
  'auth/user-disabled': 'Dieses Konto ist gesperrt.',
  'auth/too-many-requests': 'Zu viele Versuche. Bitte warte ein paar Minuten.',
  'auth/popup-blocked': 'Dein Browser hat das Fenster von Google blockiert. Erlaube es und versuch es noch einmal.',
  'auth/popup-closed-by-user': 'Die Anmeldung wurde abgebrochen.',
  'auth/cancelled-popup-request': 'Die Anmeldung wurde abgebrochen.',
  'auth/network-request-failed': NETZ,
};
const $ = (id) => document.getElementById(id);
const knoepfe = document.querySelectorAll('button');
let pass;
let geladen;
let nutzer;

// Loaded only now: before that nothing goes to Google
function firebase() {
  geladen ??= (async () => {
    const [app, auth] = await Promise.all([import(`${SDK}/firebase-app.js`), import(`${SDK}/firebase-auth.js`)]);
    const a = auth.initializeAuth(app.initializeApp(FIREBASE), {
      persistence: auth.inMemoryPersistence,
      popupRedirectResolver: auth.browserPopupRedirectResolver,
    });
    a.languageCode = 'de';
    return { ...auth, a };
  })();
  geladen.catch(() => { geladen = undefined; });
  return geladen;
}

function melden(text) { $('meldung').textContent = text; }

// The code on a line of its own, large; the explanation below in normal weight
function codeMelden(code, text) {
  const zeile = (klasse, inhalt) => Object.assign(document.createElement('span'), { className: klasse, textContent: inhalt });
  $('meldung').replaceChildren('Dein Bestätigungscode:', zeile('code', code), ...text.map((t) => zeile('mehr', t)));
}

async function tun(aufgabe) {
  melden('');
  knoepfe.forEach((k) => { k.disabled = true; });
  try {
    await aufgabe();
  } catch (fehler) {
    const netz = fehler instanceof TypeError;
    melden(fehler.meldung ?? TEXTE[fehler.code] ?? (netz ? NETZ : 'Das hat nicht geklappt. Bitte versuch es noch einmal.'));
  } finally {
    knoepfe.forEach((k) => { k.disabled = false; });
  }
}

function zeigen(teil) {
  for (const id of ['info', 'anmelden', 'bestaetigen', 'laeuft', 'fertig']) {
    $(id).hidden = !(id === teil || (id === 'info' && teil === 'anmelden'));
  }
  scrollTo(0, 0);
}

function angemeldet(antwort) {
  nutzer = antwort.user;
  $('wer').textContent = `Angemeldet als ${nutzer.email ?? 'du'}.`;
  $('passwort').value = '';
  $('code-feld').hidden = true;
  zeigen('bestaetigen');
  $('loeschen').focus();
}

$('google').addEventListener('click', () => tun(async () => {
  const f = await firebase();
  angemeldet(await f.signInWithPopup(f.a, new f.GoogleAuthProvider()));
}));

$('formular').addEventListener('submit', (ereignis) => {
  ereignis.preventDefault();
  tun(async () => {
    const f = await firebase();
    angemeldet(await f.signInWithEmailAndPassword(f.a, $('email').value.trim(), $('passwort').value));
  });
});

$('vergessen').addEventListener('click', () => tun(async () => {
  const f = await firebase();
  await f.sendPasswordResetEmail(f.a, $('email').value.trim());
  melden('Falls es zu dieser Adresse ein Konto gibt, bekommst du gleich eine E-Mail. Schau auch im Spam-Ordner nach.');
}));

async function senden(methode, pfad, inhalt, kopf = {}) {
  const antwort = await fetch(pfad, {
    method: methode,
    headers: inhalt ? { 'Content-Type': 'application/json', ...kopf } : kopf,
    body: inhalt && JSON.stringify(inhalt),
  });
  if (antwort.ok) return antwort.status === 204 ? null : antwort.json();
  const { fehler, meldung } = await antwort.json().catch(() => ({}));
  if (fehler === 'anmeldung_zu_alt' || fehler === 'link_ungueltig') {
    pass = null;
    zeigen('anmelden');
  }
  throw Object.assign(new Error('server'), { meldung });
}

// People with Apple: their sign-in exists only on the iPhone (D-18), so the address proves who they are.
// The server sends the link; its pass opens only the deletion, nothing goes to Google from here.
// Firebase's pages see the link, so it needs the code shown here. This browser remembers it for the new tab
const MERKER = 'loeschcode';
function merken(code) {
  try {
    if (code) localStorage.setItem(MERKER, code);
    else localStorage.removeItem(MERKER);
  } catch { /* Storage blocked: typed by hand */ }
}
function gemerkt() {
  try { return localStorage.getItem(MERKER) ?? ''; } catch { return ''; }
}

$('link-formular').addEventListener('submit', (ereignis) => {
  ereignis.preventDefault();
  tun(async () => {
    const feld = $('link-email');
    if (!feld.value.trim()) throw { meldung: TEXTE['auth/missing-email'] };
    if (!feld.checkValidity()) throw { meldung: TEXTE['auth/invalid-email'] };
    const { bestaetigung } = await senden('POST', '/v1/konto/loeschlink', { email: feld.value.trim() });
    merken(bestaetigung);
    codeMelden(bestaetigung, [
      'Du brauchst ihn, wenn du den Link auf einem anderen Gerät oder in einem anderen Browser öffnest.',
      'Falls es zu dieser Adresse ein Konto mit Apple-Anmeldung und ohne Passwort gibt und die Adresse bestätigt ist, bekommst du gleich eine E-Mail. Der Link darin gilt eine Stunde. Schau auch im Spam-Ordner nach.',
      'In der E-Mail steht, dass du deine Adresse bestätigst: Öffne den Link, tippe auf „Bestätigung abschließen“ und dann auf „Weiter“. So kommst du zum Löschen.',
      'Hat dein Konto ein Passwort, melde dich oben mit E-Mail und Passwort an.',
    ]);
  });
});

// Opened from the email. The pass stands behind the #, which browsers never send, and leaves the address bar at once
function linkLesen() {
  const code = new URLSearchParams(location.hash.slice(1)).get('code');
  if (!code) return;
  history.replaceState(null, '', location.pathname);
  pass = code;
  $('wer').textContent = 'Du hast den Link aus deiner E-Mail geöffnet.';
  $('bestaetigung').value = gemerkt();
  $('code-feld').hidden = false;
  zeigen('bestaetigen');
}
linkLesen();
// Link opened in a tab that already shows this page: the browser does not load it again
addEventListener('hashchange', linkLesen);

$('abbrechen').addEventListener('click', () => tun(async () => {
  if (nutzer) {
    const f = await firebase();
    await f.signOut(f.a);
  }
  nutzer = undefined;
  pass = null;
  zeigen('anmelden');
}));

$('loeschen').addEventListener('click', () => tun(async () => {
  let antwort;
  if (pass) {
    const bestaetigung = $('bestaetigung').value.trim();
    if (!bestaetigung) throw { meldung: 'Trag den Bestätigungscode ein.' };
    antwort = await senden('POST', '/v1/konto/loeschlink/einloesen', { code: pass, bestaetigung });
    merken(null);
  } else antwort = await senden('DELETE', '/v1/konto?laeuft=true', undefined, { Authorization: `Bearer ${await nutzer.getIdToken()}` });
  nutzer = undefined;
  pass = null;
  const teil = antwort?.stand === 'laeuft' ? 'laeuft' : 'fertig';
  zeigen(teil);
  document.querySelector(`#${teil} h2`).focus();
}));
