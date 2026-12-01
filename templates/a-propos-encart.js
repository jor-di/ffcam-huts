// Opening banner of the « À propos » page (figure.nightmap in templates/a-propos.html): a wireframe relief at night,
// contour rings every 100 m, with a ski tourer climbing to a lit hut window. bin/build-site inlines this file in
// place of __ENCART__, so the published page stays a single HTML file (encrypted as a whole by bin/protect-site).
// Deterministic: same sky and relief at every load.
(function () {
  const svg = document.getElementById('nightmap');
  if (!svg) return;
  const rng = seed => () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  const wob = (t, k) => 1 + .1 * Math.sin(3 * t + k) + .06 * Math.cos(5 * t - k * .7) + .03 * Math.sin(7 * t + k * 1.3);
  const lerp = (a, b, t) => a + (b - a) * t;
  const mix = (c1, c2, t) => '#' + [0, 2, 4].map(i => Math.round(lerp(parseInt(c1.slice(1 + i, 3 + i), 16), parseInt(c2.slice(1 + i, 3 + i), 16), t)).toString(16).padStart(2, '0')).join('');
  const ringPts = (cx, cy, rx, ry, k) => { const p = []; for (let a = 0; a <= 360; a += 5) { const t = a * Math.PI / 180, w = wob(t, k); p.push([cx + rx * w * Math.cos(t), cy + ry * w * Math.sin(t)]); } return p; };
  const pts = p => p.map(([x, y]) => `${x.toFixed(1)},${y.toFixed(1)}`).join(' ');
  const LINE = '#a9c2b4', LAMP = '#ffd9a0';

  // stars
  const r = rng(9); let s = `<defs>
    <linearGradient id="nm-beam" x1="0" x2="1"><stop offset="0" stop-color="${LAMP}" stop-opacity=".7"/><stop offset="1" stop-color="${LAMP}" stop-opacity="0"/></linearGradient>
    <radialGradient id="nm-halo"><stop offset="0" stop-color="${LAMP}" stop-opacity=".35"/><stop offset="1" stop-color="${LAMP}" stop-opacity="0"/></radialGradient></defs>`;
  for (let i = 0; i < 95; i++) s += `<circle cx="${(r() * 720).toFixed(1)}" cy="${(r() * 150).toFixed(1)}" r="${(r() < .1 ? 1.4 : .5 + r() * .7).toFixed(2)}" fill="#f3e7c9" opacity="${(.35 + r() * .6).toFixed(2)}"/>`;

  // wireframe relief: rings tilted and lifted by their altitude, each filled with the night colour and drawn
  // bottom to top, so the lines hidden behind the mountain disappear; every 5th ring thicker, with its altitude
  const N = 16, cx = 545, base = 232, dz = 9.5, R = 270, rings = [];
  for (let k = 0; k < N; k++) {
    const f = 1 - k / N, rx = 18 + R * f * f * .85 + R * f * .15, ry = rx * .32, cy = base - k * dz, ring = ringPts(cx, cy, rx, ry, k * .9);
    rings.push(ring);
    const major = k % 5 === 0;
    s += `<polygon points="${pts(ring)}" fill="${mix('#132a24', '#1a3830', k / N)}" stroke="${LINE}" stroke-opacity="${major ? .75 : .38}" stroke-width="${major ? 1.3 : .8}"/>`;
    if (major && k > 0 && k < N - 2) s += `<text x="${(cx + rx * .25).toFixed(1)}" y="${(cy + ry * 1.02 + 3).toFixed(1)}" font-family="IBM Plex Mono, monospace" font-size="9" fill="${LINE}" opacity=".8" paint-order="stroke" stroke="#16302a" stroke-width="3">${(900 + k * 100).toLocaleString('fr-FR')}</text>`;
  }

  // the hut, just under the summit: barely outlined, one warm window
  const [hx, hy] = rings[N - 3][Math.round(rings[N - 3].length * .2)];
  s += `<g transform="translate(${hx} ${hy + 1}) scale(1.05)">
    <ellipse class="glow" cx="0" cy="-4" rx="9" ry="6" fill="url(#nm-halo)"/>
    <path d="M-6 0 L-6 -7 L0 -12 L6 -7 L6 0 M0 -12 L8 -15.4 L14 -10.2 L14 -3.4 L6 0" fill="none" stroke="${LINE}" stroke-opacity=".3" stroke-width=".6" stroke-linejoin="round"/>
    <rect class="glow" x="-1.6" y="-5.4" width="3.2" height="3" fill="${LAMP}"/></g>`;

  // the ski tourer, lower on the left flank, skinning up towards the hut: skis with an upturned tip, two poles,
  // backpack, headlamp lighting the way
  const [sx, sy] = rings[8][Math.round(rings[8].length * .29)], c = '#060f0d';
  s += `<g transform="translate(${sx} ${sy}) rotate(-14) scale(1.3)">
    <path class="glow" d="M6.2 -21.5 L34 -28 L34 -15 Z" fill="url(#nm-beam)"/>
    <path d="M-13 0 L13 0 Q16.5 0 17.5 -2.6" fill="none" stroke="${c}" stroke-width="1.3" stroke-linecap="round"/>
    <path d="M-1 -10 L-4.5 -4.5 L-6 -.6" fill="none" stroke="${c}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M-1 -10 L3.6 -5.6 L4.2 -.6" fill="none" stroke="${c}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M-2.2 -10.4 L1.6 -10.4 L4.6 -18.6 L0.6 -19.6 Z" fill="${c}"/>
    <path d="M0.4 -19.4 Q-3.6 -18.6 -4.4 -14.6 L-1.2 -12.4 L1.2 -18.2 Z" fill="${c}"/>
    <circle cx="4.6" cy="-21.4" r="2.5" fill="${c}"/><circle cx="6.9" cy="-21.6" r=".85" fill="${LAMP}"/>
    <path d="M3.4 -17.2 L7.6 -13.2" fill="none" stroke="${c}" stroke-width="1.4" stroke-linecap="round"/>
    <path d="M7.6 -13.6 L10.6 -.4" fill="none" stroke="${c}" stroke-width=".75" stroke-linecap="round"/>
    <path d="M2.2 -16.6 L-1.4 -12.6" fill="none" stroke="${c}" stroke-width="1.3" stroke-linecap="round"/>
    <path d="M-1.6 -13 L-8.4 -.4" fill="none" stroke="${c}" stroke-width=".75" stroke-linecap="round"/></g>`;
  svg.innerHTML = s;
})();
