(() => {
  const select = document.getElementById('language');
  const nodes = [...document.querySelectorAll('[data-i18n], [data-i18n-alt], [data-i18n-aria]')];
  const attributes = [['i18n', 'textContent'], ['i18nAlt', 'alt'], ['i18nAria', 'aria-label']];
  const russian = {};
  for (const node of nodes) for (const [data, attr] of attributes) {
    const key = node.dataset[data];
    if (key) russian[key] = attr === 'textContent' ? node.textContent : node.getAttribute(attr);
  }
  const languages = { ru: russian, ...window.tsukimiTranslations };
  function setLanguage(code) {
    if (!languages[code]) code = 'ru';
    for (const node of nodes) for (const [data, attr] of attributes) {
      const key = node.dataset[data];
      if (!key) continue;
      const value = languages[code][key] ?? russian[key];
      if (attr === 'textContent') node.textContent = value;
      else node.setAttribute(attr, value);
    }
    document.documentElement.lang = code;
    select.value = code;
    document.title = code === 'ru' ? 'Tsukimi — полка для скриншотов на macOS' : 'Tsukimi — screenshot shelf for macOS';
    try { localStorage.setItem('tsukimi-language', code); } catch (_) {}
  }
  select.addEventListener('change', () => setLanguage(select.value));
  let saved;
  try { saved = localStorage.getItem('tsukimi-language'); } catch (_) {}
  setLanguage(saved || 'ru');
})();
