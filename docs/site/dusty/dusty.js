(() => {
  document.querySelectorAll('[data-copy]').forEach((button) => {
    const label = button.textContent;
    button.addEventListener('click', async () => {
      try { await navigator.clipboard.writeText(button.dataset.copy); button.textContent = 'Copied'; }
      catch { button.textContent = 'Select it'; }
      setTimeout(() => { button.textContent = label; }, 1600);
    });
  });

  // The app's disk bar: solid for files, grains for what can go. Same grid, same wind.
  const canvas = document.getElementById('disk');
  if (!canvas) return;
  const pen = canvas.getContext('2d');
  const button = document.getElementById('clean');
  const text = document.getElementById('disk-text');
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const files = 0.66, dust = 0.2, cell = 6.2, total = 494;
  let grains = [], width = 0, height = 0, cleared = 0, isClean = false, frame = 0;

  const random = (seed) => () => {
    seed = (seed + 0x6D2B79F5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };

  function lay() {
    const scale = Math.min(2, devicePixelRatio || 1);
    width = canvas.clientWidth; height = canvas.clientHeight;
    canvas.width = width * scale; canvas.height = height * scale;
    pen.setTransform(scale, 0, 0, scale, 0, 0);
    const next = random(3415), start = width * files, span = width * dust;
    grains = [];
    for (let column = 0; column < span / cell; column++) {
      const along = column / (span / cell);
      for (let row = 0; row < height / cell; row++) {
        const x = start + (column + next()) * cell, y = next() * height, weight = next();
        if (next() < 0.95 - along * 0.5) grains.push({ x, y, weight, along });
      }
    }
    draw(performance.now());
  }

  function draw(now) {
    pen.clearRect(0, 0, width, height);
    pen.fillStyle = '#8a8370';
    pen.fillRect(0, 0, width * files, height);
    pen.fillStyle = '#f3cf3a';
    const progress = cleared ? Math.min(1, (now - cleared) / 1500) : 0;
    const shown = isClean ? progress : cleared ? 1 - progress : 0;
    for (const grain of grains) {
      const delay = (1 - grain.along) * 0.45;
      const local = Math.max(0, (shown - delay) / (1 - delay));
      const alpha = (0.55 + 0.45 * grain.weight) * (1 - local);
      if (alpha < 0.02) continue;
      const x = grain.x + local * local * width * (0.5 + grain.weight);
      const y = grain.y + Math.sin(local * 5 + grain.y) * height * 0.16 * local;
      pen.globalAlpha = alpha;
      pen.beginPath(); pen.arc(x, y, 0.9 + grain.weight * 1.5, 0, 7); pen.fill();
    }
    pen.globalAlpha = 1;
    if (progress > 0 && progress < 1) frame = requestAnimationFrame(draw);
  }

  function say() {
    const free = Math.round(total * (1 - files - (isClean ? 0 : dust)));
    text.innerHTML = isClean
      ? `<b>${free} GB</b> free. Your files did not move.`
      : `<b>${free} GB</b> free, <b>${Math.round(total * dust)} GB</b> can go.`;
    button.textContent = isClean ? 'Put it back' : 'Clean this disk';
  }

  button.addEventListener('click', () => {
    isClean = !isClean;
    cleared = still ? performance.now() - 5000 : performance.now();
    cancelAnimationFrame(frame);
    say();
    frame = requestAnimationFrame(draw);
  });
  say();
  lay();
  new ResizeObserver(lay).observe(canvas);
})();
