# Bury the Light — мод музыки для DMC5, миссия 19

**Начните с `docs/HANDOFF.md`**: там запросы пользователя, что сделано, что не проверено, результаты анализа видео и пошаговый план
работы на компьютере пользователя (установка в игру, проверка файла песни, сопоставление видео, тест в игре).

- Пользователь пишет по-русски — отвечайте по-русски. Документация для пользователя (`README.md`) тоже на русском.
- Рабочая ветка: `claude/dmc5-mission-19-bury-light-ju6wyr` (не ветка по умолчанию). PR — только по просьбе пользователя.
- Репозиторий **публичный**: не коммитить песню, видео, звук/стемы из них, кэш анализа, полные тексты песни, личные ссылки и данные.

## Устройство
```
plugin/       C++ плагин REFramework: аудио-движок (секции, сетка 150 BPM, петли, переходы), Lua-API BTLAudio
mod/          готовый мод: reframework/autorun/BuryTheLight_M19.lua (логика), plugins/BuryTheLightAudio.dll, modinfo.ini
mod-tests/    тесты Lua-скрипта на макете мира DMC5 (mock_world.lua, test_controller.lua, test_e2e.lua)
tools/        run_tests.sh (все тесты), package.sh (DLL через MinGW + dist/BuryTheLight_M19.zip), analysis/ (анализ звука)
dist/         собранный мод для установки
docs/         HANDOFF.md
```

## Команды
- Все тесты: `tools/run_tests.sh` (bash, gcc/g++, ffmpeg; MinGW — для сборки Windows DLL). CI (GitHub Actions) гоняет то же самое
  и собирает DLL компилятором MSVC.
- Только скрипт: `cd mod-tests && lua test_controller.lua ../mod/reframework/autorun/BuryTheLight_M19.lua` (Lua 5.4).
- Пакет: `tools/package.sh`. DLL на Windows: `cmake -S plugin -B plugin/build -A x64 && cmake --build plugin/build --config Release`.
- Анализ звука: `python tools/analysis/btl_audio.py {info|align|repeats|transcribe|selftest}` (см. `tools/analysis/README.md`).

## Правила кода
- Тайм-коды частей песни — на сетке 150 BPM: начало сетки 2,25 с, шаг квантования 3,2 с (2 такта); статический тест это проверяет.
- Меняете карту песни или профили по умолчанию — увеличьте `CONFIG_VERSION` в скрипте и обновите ожидания тестов и таблицы в README.
- Меняете Lua-API плагина — увеличьте `BTL_VERSION` (plugin.cpp) и `PLUGIN_MIN_VERSION` (скрипт), обновите `plugin/tests/wine/smoke.lua`.
- Изменения в папке игры пользователя — только с его согласия и с резервной копией.
