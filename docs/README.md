# Tsukimi Docs

This archive contains starter Markdown documentation for the Tsukimi macOS screenshot shelf project.

Files:

```text
architecture.md
roadmap.md
development-setup.md
codex.md
```

Recommended repository placement:

```text
Tsukimi/
├── Tsukimi/
│   ├── Tsukimi.xcodeproj
│   ├── Tsukimi/
│   ├── TsukimiTests/
│   └── TsukimiUITests/
├── docs/
├── codex.md
└── README.md
```

## Сайт и переводы

GitHub Pages использует `index.html`, `site.css`, `site.js` и `translations.js` из этой папки. Русский текст находится в HTML и доступен без JavaScript; английский перевод хранится в `translations.js`. Чтобы добавить язык, создайте в `translations.js` объект с новым языковым кодом и переводами тех же ключей, затем добавьте соответствующий `<option>` в переключатель языка в `index.html`. Отсутствующие переводы показываются по-русски. Выбранный язык сохраняется в браузере.

Перед публикацией проверьте тексты, ссылки на релизы, переключение языка и отображение на мобильном экране. GitHub Pages обновится после публикации изменений в настроенную ветку и папку сайта.
