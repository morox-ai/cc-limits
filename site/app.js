(() => {
  const MINUTE = 60 * 1000;
  const HOUR = 60 * MINUTE;
  const DAY = 24 * HOUR;
  const start = Date.now();

  const providers = {
    claude: {
      name: 'Claude Code',
      five: 61,
      week: 34,
      fiveResets: start + 2 * HOUR + 38 * MINUTE,
      weekResets: start + 3 * DAY + 4 * HOUR + 30 * MINUTE,
    },
    codex: {
      name: 'Codex',
      five: 24,
      week: 12,
      fiveResets: start + 1 * HOUR + 52 * MINUTE,
      weekResets: start + 5 * DAY + 19 * HOUR + 30 * MINUTE,
    },
  };

  const settings = { zen: true, codex: true };
  const lab = { claude: 61, codex: 24 };
  const zenLab = { used: 84, left: 30 };
  const zenPresets = {
    fine: { used: 84, left: 30 },
    trouble: { used: 40, left: 240 },
  };

  let calm = false;
  let cancelIntro = () => {};

  const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  const clockTime = (date) => {
    const hours = date.getHours() % 12 || 12;
    return `${hours}:${String(date.getMinutes()).padStart(2, '0')}`;
  };
  const clockTimeWithPeriod = (date) => `${clockTime(date)} ${date.getHours() < 12 ? 'AM' : 'PM'}`;

  const formatFiveHour = (remaining) => {
    const totalMinutes = Math.floor(Math.max(0, remaining) / MINUTE);
    return `${Math.floor(totalMinutes / 60)}:${String(totalMinutes % 60).padStart(2, '0')}`;
  };

  const formatSevenDay = (remaining) => {
    const totalMinutes = Math.floor(Math.max(0, remaining) / MINUTE);
    const days = Math.floor(totalMinutes / 1440);
    const hours = Math.floor((totalMinutes % 1440) / 60);
    const minutes = totalMinutes % 60;
    if (days >= 1) return `${days}d ${hours}h`;
    if (hours >= 1) return `${hours}h ${minutes}m`;
    return `${minutes}m`;
  };

  const formatTimeToLimit = (remaining) => `~${formatSevenDay(remaining).replace(' ', '')}`;

  const forecast = (used, left, length) => {
    const elapsed = length - left;
    const noise = length * 0.05;
    if (used <= 0 || used >= 100 || elapsed < noise) return null;
    const toLimit = ((100 - used) * elapsed) / used;
    if (left - toLimit < noise) return null;
    return { toLimit, pace: left / toLimit };
  };

  const zenTint = (used, projection) => {
    if (used >= 100) return 'red';
    if (!projection) return '';
    return projection.toLimit <= 30 * MINUTE ? 'red' : 'amber';
  };

  const paceText = (projection) => `x${projection.pace.toFixed(1)} ${formatTimeToLimit(projection.toLimit)}`;

  const tint = (usage) => {
    if (usage > 80) return 'red';
    if (usage > 60) return 'amber';
    return '';
  };

  const el = (tag, className, text) => {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  };

  const fillWidth = (usage) => (usage > 0 ? Math.min(22, Math.max(5, (22 * usage) / 100)) : 0);

  const buildGroup = () => {
    const node = el('span', 's-group');
    const bar = el('span', 's-bar');
    const fill = el('i');
    const pct = el('span', 's-pct');
    const time = el('span', 's-time');
    const pace = el('span', 's-pace');
    bar.append(fill);
    node.append(bar, pct, time, pace);
    const paint = (usage, resetsAt, className, paceLabel = '') => {
      node.className = `s-group ${className}`.trim();
      fill.style.setProperty('--w', fillWidth(usage));
      pct.textContent = `${usage}%`;
      time.textContent = clockTime(new Date(resetsAt));
      pace.textContent = paceLabel;
      pace.hidden = !paceLabel;
    };
    return { node, paint };
  };

  const buildCheck = () => {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    svg.setAttribute('class', 's-check');
    svg.setAttribute('viewBox', '0 0 13 10');
    path.setAttribute('d', 'M.9 5.41 4.93 9.1 12.1.9');
    svg.append(path);
    return svg;
  };

  const statusViews = Object.fromEntries(
    [...document.querySelectorAll('[data-status]')].map((node) => {
      const view = { node, claude: buildGroup(), codex: buildGroup(), check: buildCheck(), sep: el('span', 's-sep', '│') };
      return [node.dataset.status, view];
    }),
  );

  const show = (view, children, label) => {
    const current = [...view.node.children];
    if (current.length !== children.length || current.some((child, index) => child !== children[index])) {
      view.node.replaceChildren(...children);
    }
    view.node.setAttribute('aria-label', label);
  };

  const zenProjection = (provider, now) => forecast(provider.five, provider.fiveResets - now, 5 * HOUR);

  const renderHero = () => {
    const view = statusViews.hero;
    const now = Date.now();
    const keys = settings.zen || settings.codex ? ['claude', 'codex'] : ['claude'];
    if (!settings.zen) {
      keys.forEach((key) => view[key].paint(providers[key].five, providers[key].fiveResets, tint(providers[key].five)));
      const label = keys
        .map((key) => `${providers[key].name} ${providers[key].five} percent used, resets at ${clockTime(new Date(providers[key].fiveResets))}`)
        .join(', ');
      show(view, keys.length > 1 ? [view.claude.node, view.sep, view.codex.node] : [view.claude.node], label);
      return;
    }
    const projection = calm ? null : zenProjection(providers.claude, now);
    if (!projection) {
      show(view, [view.check], 'Claude Code and Codex are on pace');
      return;
    }
    const { five, fiveResets } = providers.claude;
    view.claude.paint(five, fiveResets, `zen ${zenTint(five, projection)}`, paceText(projection));
    show(view, [view.claude.node], `Claude Code ${five} percent used, limit in ${formatSevenDay(projection.toLimit)}, before the reset at ${clockTime(new Date(fiveResets))}`);
  };

  const renderLab = () => {
    const view = statusViews.lab;
    ['claude', 'codex'].forEach((key) => view[key].paint(lab[key], providers[key].fiveResets, tint(lab[key])));
    show(view, [view.claude.node, view.sep, view.codex.node], `Claude Code ${lab.claude} percent used, Codex ${lab.codex} percent used`);
  };

  const zenVerdict = (used, left, projection) => {
    const elapsed = 5 * HOUR - left;
    if (used >= 100) return 'You are out until the reset.';
    if (used === 0) return 'Nothing spent yet.';
    if (projection) return `You run out in ${formatSevenDay(projection.toLimit)}, ${formatSevenDay(left - projection.toLimit)} before the reset.`;
    if (elapsed < 15 * MINUTE) return 'Too early to call. Zen mode sits out the first 15 minutes.';
    const spare = Math.floor(100 - (used * 5 * HOUR) / elapsed);
    if (spare < 0) return 'You run out minutes before the reset. Too close to bother you.';
    if (spare < 1) return 'You just about make it to the reset.';
    return `You reach the reset with ${spare}% to spare.`;
  };

  const renderZenLab = () => {
    const { used } = zenLab;
    const left = zenLab.left * MINUTE;
    const resetsAt = start + left;
    const projection = forecast(used, left, 5 * HOUR);
    const off = statusViews['zen-off'];
    const on = statusViews['zen-on'];
    off.claude.paint(used, resetsAt, tint(used));
    show(off, [off.claude.node], `${used} percent used, resets in ${formatFiveHour(left)}`);
    const color = zenTint(used, projection);
    if (color) {
      on.claude.paint(used, resetsAt, `zen ${color}`, projection ? paceText(projection) : '');
      show(on, [on.claude.node], projection ? `Warning: limit in ${formatSevenDay(projection.toLimit)}` : 'Limit reached');
    } else {
      show(on, [on.check], 'On pace');
    }
    document.querySelector('[data-zen-verdict]').textContent = zenVerdict(used, left, projection);
    document.querySelector('[data-zen-value="used"]').textContent = `${used}%`;
    document.querySelector('[data-zen-value="left"]').textContent = formatFiveHour(left);
    document.querySelector('[data-zen-input="used"]').setAttribute('aria-valuetext', `${used} percent`);
    document.querySelector('[data-zen-input="left"]').setAttribute('aria-valuetext', formatSevenDay(left));
    const active = Object.keys(zenPresets).find((key) => zenPresets[key].used === used && zenPresets[key].left === zenLab.left);
    document.querySelector('[data-zen-stage]').dataset.zenStage = active ?? 'custom';
    document.querySelectorAll('[data-zen-preset]').forEach((button) => {
      button.setAttribute('aria-pressed', String(button.dataset.zenPreset === active));
    });
  };

  const renderMenu = () => {
    const now = Date.now();
    const codexShown = settings.zen || settings.codex;
    document.querySelectorAll('[data-codex-part]').forEach((node) => {
      node.hidden = !codexShown;
    });
    Object.entries(providers).forEach(([key, provider]) => {
      const fiveAt = new Date(provider.fiveResets);
      const weekAt = new Date(provider.weekResets);
      const fiveRow = document.querySelector(`[data-row="${key}-five"]`);
      const weekRow = document.querySelector(`[data-row="${key}-week"]`);
      fiveRow.textContent = `5h limit: ${provider.five}% used • resets in ${formatFiveHour(provider.fiveResets - now)} • at ${clockTimeWithPeriod(fiveAt)}`;
      const projection = settings.zen && !calm ? zenProjection(provider, now) : null;
      if (projection) fiveRow.textContent += ` • ${paceText(projection)} to limit`;
      weekRow.textContent = `Weekly limit: ${provider.week}% used • resets in ${formatSevenDay(provider.weekResets - now)} • at ${WEEKDAYS[weekAt.getDay()]} ${clockTimeWithPeriod(weekAt)}`;
    });
  };

  const renderClock = () => {
    const now = new Date();
    const clock = document.querySelector('[data-clock]');
    clock.textContent = window.matchMedia('(max-width: 680px)').matches
      ? clockTimeWithPeriod(now)
      : `${WEEKDAYS[now.getDay()]} ${clockTimeWithPeriod(now)}`;
  };

  const render = () => {
    renderHero();
    renderLab();
    renderZenLab();
    renderMenu();
    renderClock();
  };

  const setupSliders = () => {
    document.querySelectorAll('[data-usage]').forEach((input) => {
      const key = input.dataset.usage;
      const output = document.querySelector(`[data-usage-value="${key}"]`);
      input.setAttribute('aria-valuetext', `${input.value} percent`);
      input.addEventListener('input', () => {
        const usage = Number(input.value);
        lab[key] = usage;
        output.textContent = `${usage}%`;
        input.setAttribute('aria-valuetext', `${usage} percent`);
        renderLab();
      });
    });
  };

  const setupZenLab = () => {
    const inputs = [...document.querySelectorAll('[data-zen-input]')];
    inputs.forEach((input) => {
      zenLab[input.dataset.zenInput] = Number(input.value);
      input.addEventListener('input', () => {
        zenLab[input.dataset.zenInput] = Number(input.value);
        renderZenLab();
      });
    });
    document.querySelectorAll('[data-zen-preset]').forEach((button) => {
      button.addEventListener('click', () => {
        Object.assign(zenLab, zenPresets[button.dataset.zenPreset]);
        inputs.forEach((input) => {
          input.value = zenLab[input.dataset.zenInput];
        });
        renderZenLab();
      });
    });
  };

  const setupAppearance = () => {
    const stage = document.querySelector('[data-stage]');
    const buttons = document.querySelectorAll('[data-appearance]');
    buttons.forEach((button) => {
      button.addEventListener('click', () => {
        stage.dataset.stage = button.dataset.appearance;
        buttons.forEach((other) => other.setAttribute('aria-pressed', String(other === button)));
      });
    });
  };

  const setupMenu = () => {
    const desktop = document.querySelector('[data-desktop]');
    const trigger = document.querySelector('[data-status-btn]');
    const menu = document.querySelector('[data-menu]');
    const setOpen = (open) => {
      menu.classList.toggle('closed', !open);
      trigger.setAttribute('aria-expanded', String(open));
    };
    trigger.addEventListener('click', () => {
      cancelIntro();
      setOpen(menu.classList.contains('closed'));
    });
    const codexToggle = menu.querySelector('[data-toggle="codex"]');
    const zenToggle = menu.querySelector('[data-toggle="zen"]');
    const renderToggles = () => {
      zenToggle.setAttribute('aria-pressed', String(settings.zen));
      codexToggle.setAttribute('aria-pressed', String(settings.zen || settings.codex));
      codexToggle.disabled = settings.zen;
      renderHero();
      renderMenu();
    };
    zenToggle.addEventListener('click', () => {
      cancelIntro();
      settings.zen = !settings.zen;
      renderToggles();
    });
    codexToggle.addEventListener('click', () => {
      settings.codex = !settings.codex;
      renderToggles();
    });
    menu.querySelectorAll('[data-menu-close]').forEach((button) => {
      button.addEventListener('click', () => {
        setOpen(false);
        trigger.focus();
      });
    });
    desktop.addEventListener('click', (event) => {
      if (!menu.contains(event.target) && !trigger.contains(event.target)) {
        cancelIntro();
        setOpen(false);
      }
    });
    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && !menu.classList.contains('closed')) setOpen(false);
    });
    return setOpen;
  };

  const playIntro = (setOpen) => {
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      setOpen(true);
      return;
    }
    const settle = () => {
      calm = false;
      renderHero();
      renderMenu();
    };
    let timer;
    cancelIntro = () => {
      clearTimeout(timer);
      if (calm) settle();
    };
    calm = true;
    renderHero();
    renderMenu();
    timer = setTimeout(() => {
      settle();
      statusViews.hero.node.classList.add('arrive');
      timer = setTimeout(() => setOpen(true), 700);
    }, 1800);
  };

  const setupCopy = () => {
    const announce = document.querySelector('[data-announce]');
    const fallbackSelect = (button) => {
      const code = button.parentElement.querySelector('code');
      const range = document.createRange();
      range.selectNodeContents(code);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      announce.textContent = 'Could not copy automatically. The command is selected: press Command C.';
    };
    document.querySelectorAll('[data-copy]').forEach((button) => {
      let timer;
      button.addEventListener('click', async () => {
        try {
          await navigator.clipboard.writeText(button.dataset.copy);
          button.classList.add('done');
          announce.textContent = 'Copied to clipboard.';
          clearTimeout(timer);
          timer = setTimeout(() => button.classList.remove('done'), 1600);
        } catch {
          fallbackSelect(button);
        }
      });
    });
  };

  const setupNav = () => {
    const nav = document.querySelector('[data-nav]');
    const update = () => nav.classList.toggle('scrolled', window.scrollY > 8);
    window.addEventListener('scroll', update, { passive: true });
    update();
  };

  document.querySelectorAll('[data-usage]').forEach((input) => {
    lab[input.dataset.usage] = Number(input.value);
    document.querySelector(`[data-usage-value="${input.dataset.usage}"]`).textContent = `${input.value}%`;
  });

  setupZenLab();
  render();
  setupSliders();
  setupAppearance();
  const setMenuOpen = setupMenu();
  setupCopy();
  setupNav();
  playIntro(setMenuOpen);
  setInterval(() => {
    renderHero();
    renderMenu();
    renderClock();
  }, 30 * 1000);
  window.addEventListener('resize', renderClock, { passive: true });
})();
