/// The page that a device without the app opens in its browser.
///
/// It loads nothing from anywhere else, because the devices may be offline. The
/// [nonce] marks the only script and style that the browser may use.
String browserPage(String nonce) => _page.replaceAll('NONCE', nonce);

const _page = r'''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>FerryDrop</title>
<style nonce="NONCE">
:root {
  color-scheme: light dark;
  --page: #f5fafc; --card: #fff; --text: #171c1f; --quiet: #4a5a61;
  --line: #c3ced3; --main: #00677d; --on-main: #fff; --bad: #a3211b;
}
@media (prefers-color-scheme: dark) {
  :root {
    --page: #0f1416; --card: #1a2124; --text: #dee3e6; --quiet: #a9b8be;
    --line: #3f4a4f; --main: #7cd2ea; --on-main: #003642; --bad: #ffb4ab;
  }
}
* { box-sizing: border-box; }
body {
  margin: 0 auto; padding: 24px 16px 48px; max-width: 640px;
  background: var(--page); color: var(--text);
  font: 16px/1.5 system-ui, sans-serif;
}
header { display: flex; gap: 12px; align-items: center; margin: 0 0 16px; }
header svg { flex: none; }
h1 { font-size: 24px; margin: 0; min-width: 0; overflow-wrap: anywhere; }
h2 { font-size: 18px; margin: 0 0 4px; }
p { margin: 0 0 12px; color: var(--quiet); }
section {
  background: var(--card); border: 1px solid var(--line); border-radius: 16px;
  padding: 20px; margin-bottom: 16px;
}
[hidden] { display: none !important; }
button, .button {
  display: inline-block; min-height: 44px; padding: 10px 20px; border: 0;
  border-radius: 22px; background: var(--main); color: var(--on-main);
  font: inherit; font-weight: 600; text-decoration: none; cursor: pointer;
}
button.quiet { background: none; color: var(--main); border: 1px solid var(--line); }
button:disabled { opacity: .5; cursor: default; }
:focus-visible { outline: 3px solid var(--main); outline-offset: 2px; }
#code {
  width: 9ch; min-height: 48px; padding: 8px 12px; margin: 0 8px 12px 0;
  border: 1px solid var(--line); border-radius: 8px;
  background: var(--page); color: var(--text); font: 24px ui-monospace, monospace;
}
textarea {
  width: 100%; padding: 12px; margin: 8px 0; border: 1px solid var(--line);
  border-radius: 8px; background: var(--page); color: var(--text); font: inherit;
}
.text { white-space: pre-wrap; }
ul { list-style: none; margin: 0; padding: 0; }
li {
  display: flex; gap: 12px; align-items: center; padding: 10px 0;
  border-top: 1px solid var(--line);
}
li > div { flex: 1; min-width: 0; overflow-wrap: anywhere; }
small { color: var(--quiet); display: block; }
#drop.over { outline: 3px dashed var(--main); }
progress { width: 100%; height: 12px; accent-color: var(--main); }
.actions { display: flex; flex-wrap: wrap; gap: 8px; }
.bad { color: var(--bad); }
#all p { margin: 8px 0 12px; }
#all p:empty { display: none; }
</style>
</head>
<body>
<header>
  <!-- The same shapes as app/assets/logo/ferrydrop.svg. -->
  <svg width="40" height="40" viewBox="0 0 1024 1024" aria-hidden="true">
    <defs><linearGradient id="logoColor" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0893A8"/><stop offset="1" stop-color="#004F63"/></linearGradient></defs>
    <rect width="1024" height="1024" rx="230" fill="url(#logoColor)"/>
    <g transform="translate(512 512) scale(0.92) translate(-512 -545)">
      <path d="M462 214H562V392H652L512 552L372 392H462Z" fill="#fff" stroke="#fff" stroke-width="32" stroke-linejoin="round"/>
      <path d="M224 612H800L722 752Q706 780 674 780H350Q318 780 302 752Z" fill="#fff" stroke="#fff" stroke-width="24" stroke-linejoin="round"/>
      <path d="M232 866q70 -56 140 0t140 0t140 0t140 0" fill="none" stroke="#FFC247" stroke-width="44" stroke-linecap="round"/>
    </g>
  </svg>
  <h1 id="title">FerryDrop</h1>
</header>
<noscript><p>Turn on JavaScript to use FerryDrop.</p></noscript>

<section id="connect" hidden>
  <h2><label for="code">Enter the code from the FerryDrop app</label></h2>
  <p>It is the six-digit code next to the QR code.</p>
  <form id="codeForm">
    <input id="code" inputmode="numeric" autocomplete="off" maxlength="6"
      pattern="[0-9]{6}" required>
    <button>Connect</button>
  </form>
</section>

<p id="message" role="status"></p>

<main id="main" hidden>
  <section>
    <h2>Get files</h2>
    <p id="empty">Files that the other person chooses will appear here.</p>
    <div id="all" hidden>
      <div class="actions">
        <a id="downloadAll" class="button" href="/api/all-files" download="FerryDrop.zip"></a>
        <button id="savePhotos" class="quiet" hidden></button>
      </div>
      <p id="allHint"></p>
      <p id="photoStatus" role="status"></p>
    </div>
    <ul id="files"></ul>
  </section>
  <section id="texts" hidden>
    <h2>Texts for you</h2>
    <ul id="textList"></ul>
  </section>
  <section id="drop">
    <h2>Send files</h2>
    <div id="choose">
      <p>Choose files, or drop them here. The other person must accept them.</p>
      <div class="actions">
        <button id="pickFiles">Choose files</button>
        <button id="pickFolder" class="quiet">Choose a folder</button>
      </div>
      <input id="fileInput" type="file" multiple hidden>
      <input id="folderInput" type="file" webkitdirectory hidden>
    </div>
    <div id="sending" hidden>
      <p id="sendStatus" role="status"></p>
      <progress id="bar" max="1" value="0" aria-label="Sending"></progress>
      <p id="speed"></p>
      <p>Keep this page open until it finishes.</p>
      <button id="cancel" class="quiet">Cancel</button>
    </div>
  </section>
  <section>
    <h2><label for="text">Send a text or link</label></h2>
    <textarea id="text" rows="3"></textarea>
    <div class="actions"><button id="sendText">Send text</button></div>
    <p id="textStatus" role="status"></p>
  </section>
</main>

<script nonce="NONCE">
'use strict';
const $ = (id) => document.getElementById(id);
const wait = (ms) => new Promise((done) => setTimeout(done, ms));

const explain = {
  declined: 'The other person did not accept the files.',
  cancelled: 'The transfer was cancelled.',
  not_paired: 'This page is no longer connected. Get a new code from the app.',
  storage_full: 'The other device does not have enough free space.',
  storage_failed: 'The other device could not save a file.',
  corrupted: 'A file arrived damaged. Please send it again.',
  busy: 'The other device is busy. Please try again.',
  connection_lost: 'The connection was lost. Check that both devices are on the same Wi-Fi.',
  unreadable: 'A file could not be read. It may have been moved or changed.',
  incompatible: 'Something went wrong. Please try again.',
};

function say(text, bad) {
  $('message').textContent = text;
  $('message').className = bad ? 'bad' : '';
}

function formatSize(bytes) {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  let unit = 0;
  while (bytes >= 1000 && unit < units.length - 1) { bytes /= 1000; unit++; }
  return bytes.toFixed(unit > 1 && bytes < 100 ? 1 : 0) + ' ' + units[unit];
}

function formatTime(seconds) {
  // In steps of five seconds until the end, so that the number does not jump
  // around with small changes in speed.
  seconds = Math.max(1, Math.round(seconds));
  if (seconds > 10) seconds = Math.ceil(seconds / 5) * 5;
  if (seconds === 1) return 'about 1 second left';
  if (seconds < 60) return `about ${seconds} seconds left`;
  const minutes = Math.round(seconds / 60);
  return minutes < 60 ? `about ${minutes} min left`
    : `about ${Math.floor(minutes / 60)} h ${minutes % 60} min left`;
}

async function call(method, path, body, signal) {
  let response;
  try {
    response = await fetch('/api/' + path, {
      method, signal,
      headers: { 'X-FerryDrop': '1' },
      body: body && !(body instanceof ArrayBuffer) ? JSON.stringify(body) : body,
    });
  } catch (error) {
    if (signal?.aborted) throw Error('cancelled');
    throw Error('connection_lost');
  }
  const answer = await response.json().catch(() => ({}));
  if (!response.ok) throw Error(answer.error || 'incompatible');
  return answer;
}

// SHA-256 for data that arrives in pieces, which browsers do not offer.
class Sha256 {
  constructor() {
    this.state = new Int32Array([
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
    this.words = new Int32Array(64);
    this.rest = new Uint8Array(0);
    this.length = 0;
  }
  add(bytes) {
    this.length += bytes.length;
    if (this.rest.length) {
      const joined = new Uint8Array(this.rest.length + bytes.length);
      joined.set(this.rest);
      joined.set(bytes, this.rest.length);
      bytes = joined;
    }
    const end = bytes.length - bytes.length % 64;
    for (let i = 0; i < end; i += 64) this.block(bytes, i);
    this.rest = bytes.slice(end);
  }
  block(bytes, start) {
    const w = this.words, k = Sha256.k, s = this.state;
    for (let i = 0; i < 16; i++, start += 4) {
      w[i] = bytes[start] << 24 | bytes[start + 1] << 16 |
        bytes[start + 2] << 8 | bytes[start + 3];
    }
    for (let i = 16; i < 64; i++) {
      const x = w[i - 15], y = w[i - 2];
      w[i] = w[i - 16] + w[i - 7] +
        ((x >>> 7 | x << 25) ^ (x >>> 18 | x << 14) ^ x >>> 3) +
        ((y >>> 17 | y << 15) ^ (y >>> 19 | y << 13) ^ y >>> 10) | 0;
    }
    let a = s[0], b = s[1], c = s[2], d = s[3];
    let e = s[4], f = s[5], g = s[6], h = s[7];
    for (let i = 0; i < 64; i++) {
      const t = h + ((e >>> 6 | e << 26) ^ (e >>> 11 | e << 21) ^ (e >>> 25 | e << 7)) +
        (e & f ^ ~e & g) + k[i] + w[i] | 0;
      const u = ((a >>> 2 | a << 30) ^ (a >>> 13 | a << 19) ^ (a >>> 22 | a << 10)) +
        (a & b ^ a & c ^ b & c) | 0;
      h = g; g = f; f = e; e = d + t | 0; d = c; c = b; b = a; a = t + u | 0;
    }
    s[0] += a; s[1] += b; s[2] += c; s[3] += d;
    s[4] += e; s[5] += f; s[6] += g; s[7] += h;
  }
  finish() {
    const bits = this.length * 8;
    const tail = new Uint8Array(this.rest.length < 56 ? 64 : 128);
    tail.set(this.rest);
    tail[this.rest.length] = 0x80;
    const view = new DataView(tail.buffer);
    view.setUint32(tail.length - 8, Math.floor(bits / 2 ** 32));
    view.setUint32(tail.length - 4, bits % 2 ** 32);
    for (let i = 0; i < tail.length; i += 64) this.block(tail, i);
    return Array.from(this.state, (word) =>
      (word >>> 0).toString(16).padStart(8, '0')).join('');
  }
}
Sha256.k = new Int32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]);

// Keeping this device awake during a transfer. A sleeping device stops it. This
// page cannot see its own downloads, so the app reports them.

let stopSending = null;
let downloading = false;
let loadingPhotos = false;
let lock = null;
let isLocking = false;

async function keepAwake() {
  if (isLocking) return;
  isLocking = true;
  const wanted = () => (stopSending || downloading || loadingPhotos) && !document.hidden;
  try {
    if (wanted() && (!lock || lock.released)) {
      lock = await navigator.wakeLock.request('screen');
    }
    if (!wanted() && lock) {
      await lock.release();
      lock = null;
    }
  } catch {
    // This browser cannot do it, or refuses to save power.
  }
  isLocking = false;
}

// Browsers let the device sleep again whenever the page is hidden.
document.addEventListener('visibilitychange', keepAwake);

// Connecting.

async function connect(secret) {
  say('Connecting…');
  try {
    await call('POST', 'connect', { secret });
    await refresh();
  } catch (error) {
    $('connect').hidden = false;
    $('code').value = '';
    $('code').focus();
    say({
      declined: 'That code is not right. Please check it and try again.',
      out_of_step: 'This code has ended. Get a new one from the app.',
    }[error.message] || explain[error.message] || explain.incompatible, true);
  }
}

$('codeForm').addEventListener('submit', (event) => {
  event.preventDefault();
  connect($('code').value);
});

// Getting files.

let shown = '';

async function refresh() {
  const { name, files, texts, isDownloading } = await call('GET', 'files');
  downloading = isDownloading;
  keepAwake();
  $('connect').hidden = true;
  $('main').hidden = false;
  $('title').textContent = 'Connected to ' + name;
  say('');
  const key = JSON.stringify([files, texts]);
  if (key === shown) return;
  shown = key;
  showTexts(texts);
  $('empty').hidden = files.length > 0;
  showAll(files);
  $('files').replaceChildren(...files.map((file) => {
    const item = document.createElement('li');
    const text = document.createElement('div');
    text.textContent = file.name;
    const size = document.createElement('small');
    size.textContent = formatSize(file.size);
    text.append(size);
    const link = document.createElement('a');
    link.className = 'button';
    link.href = '/api/files/' + file.id;
    link.download = file.name.split('/').pop();
    link.textContent = 'Download';
    link.setAttribute('aria-label', 'Download ' + file.name);
    item.append(text, link);
    return item;
  }));
}

function showAll(files) {
  const total = files.reduce((sum, file) => sum + file.size, 0);
  $('downloadAll').hidden = $('allHint').hidden = files.length < 2;
  $('downloadAll').textContent = `Download all ${files.length} files`;
  $('allHint').textContent = `One zip file, ${formatSize(total)}. ` + (isApple
    ? 'Open it in the Files app to unpack it.' : 'Open it to unpack it.');
  offerPhotos(files);
  $('all').hidden = files.length < 2 && $('savePhotos').hidden;
}

// Saving photos on an iPhone or iPad. Only the system's share menu can put them
// in Photos. It needs the files in memory, so they go in small groups.

const isApple = /iPhone|iPad/.test(navigator.userAgent) ||
  // An iPad says that it is a Mac.
  (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
const photoTypes = {
  jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', gif: 'image/gif',
  heic: 'image/heic', heif: 'image/heif', webp: 'image/webp',
  mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime',
};
const maxGroupFiles = 30;
const maxGroupBytes = 150e6;
const savedPhotos = new Set();
let photos = [];
let group = [];
let ready = null;

const typeOf = (file) => photoTypes[file.name.split('.').pop().toLowerCase()];

function canSave(files) {
  try {
    return navigator.canShare({ files });
  } catch {
    return false;
  }
}

function offerPhotos(files) {
  photos = !isApple ? [] : files.filter((file) => typeOf(file) &&
    file.size <= maxGroupBytes &&
    canSave([new File([''], 'a.' + file.name.split('.').pop(), { type: typeOf(file) })]));
  if (!loadingPhotos && !ready) nextPhotos();
}

function nextPhotos() {
  const left = photos.filter((file) => !savedPhotos.has(file.id));
  let bytes = 0;
  group = left.slice(0, maxGroupFiles).filter((file) => (bytes += file.size) <= maxGroupBytes);
  const button = $('savePhotos');
  button.hidden = !group.length;
  button.disabled = false;
  button.textContent = `Save ${savedPhotos.size ? 'the next ' : ''}` +
    `${group.length} to Photos`;
}

async function loadPhotos() {
  loadingPhotos = true;
  keepAwake();
  $('savePhotos').disabled = true;
  const loaded = [];
  try {
    for (const [index, file] of group.entries()) {
      $('photoStatus').textContent = `Loading ${index + 1} of ${group.length}…`;
      const response = await fetch('/api/files/' + file.id);
      if (!response.ok) throw Error('unreadable');
      loaded.push(new File([await response.arrayBuffer()],
        file.name.split('/').pop(), { type: typeOf(file) }));
    }
    ready = loaded;
  } catch {
    $('photoStatus').textContent =
      'The photos could not be loaded. Please try again, or use Download all.';
  }
  loadingPhotos = false;
  keepAwake();
  $('savePhotos').disabled = false;
}

$('savePhotos').onclick = async () => {
  if (!ready) await loadPhotos();
  if (!ready) return;
  $('photoStatus').textContent = '';
  $('savePhotos').disabled = true;
  try {
    await navigator.share({ files: ready });
    group.forEach((file) => savedPhotos.add(file.id));
    ready = null;
    nextPhotos();
    $('photoStatus').textContent = $('savePhotos').hidden
      ? 'All photos and videos were handed over.' : '';
  } catch (error) {
    $('savePhotos').disabled = false;
    if (error.name === 'AbortError') {
      // The person closed the menu.
    } else if (error.name === 'NotAllowedError') {
      // Loading took so long that Safari wants another tap.
      $('savePhotos').textContent = 'Open the save menu';
      $('photoStatus').textContent = 'Ready. Tap again, then choose Save Images or Save Items.';
    } else {
      ready = null;
      nextPhotos();
      $('photoStatus').textContent = 'This did not work here. Please use Download all.';
    }
  }
};

function showTexts(texts) {
  $('texts').hidden = !texts.length;
  $('textList').replaceChildren(...texts.map((text) => {
    const item = document.createElement('li');
    const content = document.createElement('div');
    content.className = 'text';
    content.textContent = text;
    const copy = document.createElement('button');
    copy.textContent = 'Copy';
    copy.onclick = async () => {
      try {
        await navigator.clipboard.writeText(text);
        copy.textContent = 'Copied';
      } catch {
        // The browser refused, so select it for copying by hand.
        getSelection().selectAllChildren(content);
      }
    };
    item.append(content, copy);
    return item;
  }));
}

$('sendText').onclick = async () => {
  const text = $('text').value;
  if (!text.trim()) return;
  $('sendText').disabled = true;
  try {
    await call('POST', 'text', { text });
    $('text').value = '';
    $('textStatus').textContent = 'Sent.';
  } catch (error) {
    $('textStatus').textContent = new Blob([text]).size > 200000
      ? 'This text is too long. Please send it as a file.'
      : explain[error.message] || explain.incompatible;
  }
  $('sendText').disabled = false;
};

async function keepRefreshing() {
  for (;;) {
    await wait(2000);
    if ($('main').hidden) continue;
    try {
      await refresh();
    } catch (error) {
      downloading = false;
      keepAwake();
      if (error.message === 'not_paired') {
        $('main').hidden = true;
        $('connect').hidden = false;
      }
      say(error.message === 'connection_lost'
        ? 'Not connected. Sharing may have stopped, or the Wi-Fi may have dropped.'
        : explain[error.message], true);
    }
  }
}

// Sending files. Each file goes in pieces, so that a lost connection costs at
// most one piece and the browser never holds a whole file.

const pieceSize = 8 * 1024 * 1024;

async function sendFile(base, index, file, received, signal, onProgress) {
  const checksum = new Sha256();
  let hashed = 0;
  let failures = 0;
  while (true) {
    const start = Math.min(received, hashed);
    if (start === file.size) break;
    const piece = await file.slice(start, start + pieceSize).arrayBuffer()
      .catch(() => { throw Error('unreadable'); });
    const end = start + piece.byteLength;
    if (end > hashed) {
      checksum.add(new Uint8Array(piece, hashed - start));
      hashed = end;
    }
    if (end <= received) continue;
    try {
      await call('PUT', `${base}/files/${index}?offset=${received}`,
        piece.slice(received - start), signal);
      received = end;
      failures = 0;
    } catch (error) {
      if (signal.aborted || ++failures > 5) throw error;
      await wait(1000 * failures);
      received = (await status(base, signal))[index].received;
    }
    onProgress(received);
  }
  await retry(signal, () =>
    call('POST', `${base}/files/${index}/finish`, { sha256: checksum.finish() }, signal));
}

const status = (base, signal) => retry(signal, async () =>
  (await call('GET', base, undefined, signal)).files);

async function retry(signal, action) {
  for (let failures = 1; ; failures++) {
    try {
      return await action();
    } catch (error) {
      if (signal.aborted || error.message !== 'connection_lost' || failures > 5) throw error;
      await wait(1000 * failures);
    }
  }
}

async function send(list) {
  const files = Array.from(list);
  if (!files.length || stopSending) return;
  const total = files.reduce((sum, file) => sum + file.size, 0);
  const id = Array.from(crypto.getRandomValues(new Uint8Array(16)),
    (byte) => byte.toString(16).padStart(2, '0')).join('');
  const base = 'transfers/' + id;
  const stop = stopSending = new AbortController();
  keepAwake();
  const label = files.length === 1 ? files[0].name : `${files.length} files`;
  $('choose').hidden = true;
  $('sending').hidden = false;
  $('bar').value = 0;
  $('speed').textContent = formatSize(total);
  $('sendStatus').className = '';
  $('sendStatus').textContent = `Waiting for the other person to accept ${label}…`;
  let result;
  try {
    await call('PUT', base, {
      files: files.map((file) => ({
        path: file.webkitRelativePath || file.name, size: file.size,
      })),
    }, stop.signal);
    $('sendStatus').textContent = `Sending ${label}…`;
    const began = performance.now();
    let before = 0;
    for (const [index, file] of files.entries()) {
      await sendFile(base, index, file, 0, stop.signal, (received) => {
        const sent = before + received;
        const seconds = (performance.now() - began) / 1000;
        $('bar').value = sent / total;
        $('speed').textContent = `${formatSize(sent)} of ${formatSize(total)}, ` +
          `${formatSize(sent / seconds)} per second, ` +
          formatTime((total - sent) * seconds / sent);
      });
      before += file.size;
    }
    result = `Sent ${label}.`;
  } catch (error) {
    call('DELETE', base).catch(() => {});
    result = explain[error.message] || explain.incompatible;
    $('sendStatus').className = 'bad';
  }
  stopSending = null;
  keepAwake();
  $('sending').hidden = true;
  $('choose').hidden = false;
  $('choose').firstElementChild.textContent = result;
  $('fileInput').value = $('folderInput').value = '';
}

$('pickFiles').onclick = () => $('fileInput').click();
$('pickFolder').onclick = () => $('folderInput').click();
$('pickFolder').hidden = !('webkitdirectory' in $('folderInput')) ||
  matchMedia('(pointer: coarse)').matches;
$('fileInput').onchange = $('folderInput').onchange = (event) => send(event.target.files);
$('cancel').onclick = () => stopSending?.abort();
$('drop').ondragover = (event) => { event.preventDefault(); $('drop').className = 'over'; };
$('drop').ondragleave = () => { $('drop').className = ''; };
$('drop').ondrop = (event) => {
  event.preventDefault();
  $('drop').className = '';
  send(event.dataTransfer.files);
};
addEventListener('beforeunload', (event) => { if (stopSending) event.preventDefault(); });

// Starting. The QR code carries its secret after the "#".

const secret = location.hash.slice(1);
history.replaceState(null, '', '/');
if (secret) {
  connect(secret);
} else {
  // A reloaded page may still be connected.
  refresh().catch(() => { $('connect').hidden = false; $('code').focus(); });
}
keepRefreshing();
</script>
</body>
</html>
''';
