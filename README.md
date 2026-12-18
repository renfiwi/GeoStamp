<p align="center">
  <img src="GeoStemp/GeoStemp/Resources/Assets.xcassets/AppIcon.appiconset/lightApp.png" width="280" alt="GeoStamp Light">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="GeoStemp/GeoStemp/Resources/Assets.xcassets/AppIcon.appiconset/darkApp.png" width="280" alt="GeoStamp Dark">
</p>

<h1 align="center">GeoStamp</h1>

<p align="center">
  <strong>Запись и анализ прогулок на iPhone</strong>
</p>

<p align="center">
  <code>v0.0.9</code> · Начальная версия · <code>iOS 26+</code>
</p>

## Возможности

- Записывает GPS, активность и шаги, сохраняет прогулки на устройстве.
- Убирает выбросы, сглаживает координаты и отмечает пропуски на карте.
- Различает ходьбу, поездки и остановки. Показывает карту, график скорости и статистику.

## Быстрый запуск

1. Открой [проект Xcode](GeoStemp/GeoStemp.xcodeproj/project.pbxproj) через `open GeoStemp/GeoStemp.xcodeproj` из корня репозитория и запусти схему `GeoStemp` в Debug.
2. В приложении открой **Настройки → Мои прогулки → Стромынка — Алексеевская**. В обеих конфигурациях пример закреплён над историей. Геометрия маршрута реальная, наблюдения смоделированы. Его можно открыть без сервера.

Для обработки новых прогулок запусти сервер из корня репозитория.

```sh
docker compose up --build -d --wait
```

[Руководство пользователя](docs/USER_GUIDE.md) · [Документация сервера](backend/README.md)
