# 02. Свой проект

Список собираемых сервисов задаётся один раз в `components` файла
[release.template.json](../release/release.template.json). Для каждого компонента нужен каталог
с тем же именем и Dockerfile. Используйте строчные латинские буквы и цифры, разделённые при необходимости дефисом.

## Пример с одним сервисом

1. Создайте `my-app/Dockerfile`. За основу возьмите [Dockerfile API](../api/Dockerfile).
   В стадии `test` запускайте тесты своего приложения, последней сделайте рабочую стадию.
   Закрепите базовые образы по digest. Для приложения без Python и Node.js замените обе стадии своими.
2. В манифесте замените **только** поля `components` и `images` следующим фрагментом.
   Сохраните `schema`, `source`, `compat` и остальные поля.

```json
{
  "components": [{
    "name": "my-app", "repo": "__REPO__", "commit": "__COMMIT__", "version": "__VERSION__",
    "image": "projects/__STACK__/my-app:__VERSION__@__MY_APP_DIGEST__"
  }],
  "images": ["projects/__STACK__/my-app:__VERSION__@__MY_APP_DIGEST__"]
}
```

3. В [Compose](../release/compose.release.yaml) оставьте один сервис `my-app`.
   Его образ задайте строкой ниже. Пропишите собственный healthcheck, порты и тома.
   Для маркера digest имя переводится в верхний регистр, дефисы заменяются на подчёркивания.

```yaml
image: ${STACK_REGISTRY:?}/projects/__STACK__/my-app:__VERSION__@__MY_APP_DIGEST__
```

4. Замените [параметры](../release/parameters.yaml) и локальные значения из [главы 03](03-configuration.md).
   Если настроек нет, задайте `schema: 1`, `parameters: []`, `secrets: []` и оставьте локальные файлы пустыми.
5. Обновите [CHANGELOG](../CHANGELOG.md) и выполните `make ci`, затем `make dev` и `make down`.
   Проверьте endpoint своего приложения. Когда демо больше не нужно, уберите каталоги исходников api и web,
   патчи demo, отдельный workflow demo-images, его скрипт и Dockerfile.bundle. Обновите ссылки в своей документации.

## Другие варианты

- Для нескольких сервисов повторите шаги 1–3 для каждого. Не добавляйте `build` и ссылки на исходники
  в Compose релиза. Агент получает готовые образы из реестра.
- Для внешнего готового образа нужен импорт в реестр проекта с фиксацией digest.
  Пример с Skopeo, Docker socket и постоянными данными есть в [stvor-stack-portainer](https://github.com/iamletenkov/stvor-stack-portainer).
  Выдавайте доступ к Docker socket только доверенному приложению.

При обновлении шаблона сравнивайте [сборку](../scripts/release.sh), [публикацию](../stvor-stack-publish.sh)
и файлы CI с одной выбранной ревизией. Обновляйте их в отдельном PR или MR и повторяйте `make ci`.

---

← [01. Первый запуск](01-start.md)　·　[Содержание](README.md)　·　[03. Конфигурация и совместимость](03-configuration.md) →
