# HANDOFF: продолжение работы на ПК с игрой

Файл для новой сессии, у которой есть доступ к компьютеру с DMC5. Код и README описывают мод полностью. Здесь собрано только то, чего в репозитории нет: задача, выводы из исследования, непроверенные гипотезы и план.

## Задача пользователя (дословно)

> Мне нужен мод на devil may cry 5 который работает в связке с кооп модом (COOP Trainer for Devil May Cry 5, Nexus 353) и этим (SSSiyan's Collaborative Cheat Trainer, Nexus 369). Он должен исправлять пвп в мультиплеере (полная работоспособность всех приёмов, микростагеров, свойств и т.п как в битвах с боссами)

Пользователь пишет по-русски. Отвечать по-русски.

## Состояние

- Ветка `claude/dmc5-pvp-multiplayer-mod-c1cpi9`. Мод: `reframework/autorun/DMC5_PvPFix.lua` и `reframework/autorun/DMC5_PvPFix/*.lua`.
- Тесты на модели игры проходят. Запуск: `pip install lupa` и `python3 tests/run_tests.py`. Модель: `tests/mock_reframework.lua`, `tests/world.lua`.
- **В реальной игре мод ни разу не запускался.** Главная задача сессии на ПК — первый запуск и подгонка мода по реальным данным.
- Новое в последнем коммите:
  - удары «вы → другой игрок» теперь записываются в лог с меткой `[out]` и счётчиком `your hits on remote` (только запись, без изменений);
  - добавлен `tools/find_damage_methods.py`.

## Что взято из внешних источников (в репозитории их нет)

**SSSiyan trainer, опция PVP**: `src/mods/HeavyDay.cpp` в https://github.com/youwereeatenbyalid/sssiyan_trainer.
- По смещению `+0xF4` у персонажа хранится его роль: 1 = враг, 2 = игрок/мастер, 3 = сетевой «фантом» (coop dummy).
- `pvp2` (паттерн `41 8B 86 F4 00 00 00`): если цель имеет роль 3 (фантом), её роль подменяется на 2, чтобы удар прошёл. Если цель имеет роль 2, подменяется на 3, чтобы V не бил себя своими призывами.
- `pvp1` (`83 BB F4 00 00 00 01`): проверка «это враг?» проходит для игроков.
- `damageall` (`41 8B 40 20 83 F9 01`): для большинства значений `r10` вместо `[r8+0x20]` подставляется 2.
- `danteclientside`: `[rdx+0x5C]` (NetworkObjectType) принудительно считается 0x10 (Master).
- `combatmode`: `[r14+0x93] = 1`.
- `rgmod`: Royal Guard ×10 (`rgmult = 10.0`). **Общего множителя урона ×10 там нет.**
- Опция должна быть включена у всех игроков.

**Подтверждённое имя метода**: `app.Player.attackHitCore(app.HitController.DamageInfo)` и его переопределения в `app.PlayerNero`, `app.PlayerDante`, `app.PlayerV`, `app.PlayerVergilPL`. Источник — https://github.com/niczapol/dmc5-dualsense-mod (`Plugin/DMC5DualSense.cs`). Там же используется `app.PlayerVergilPL.setBeowulfJustReleaseRate(app.HitController.DamageInfo)`. Других имён методов урона в публичных источниках нет. Поэтому мод ищет их при запуске (`discovery.lua`).

**Типы, поля и значения перечислений** взяты из https://github.com/alphazolam/RE_RSZ (`rszdmc5.json`) и https://github.com/kagenocookie/REE-Lib-Resources (`dmc5/il2cpp_cache.json`). Они уже перенесены в `gamedata.lua`.

**REFramework** пишет лог `re2_framework_log.txt`, а `json.dump_file` сохраняет файлы в `reframework/data/`. Оба лежат в папке игры. Если папка игры недоступна для записи, всё это оказывается в `%APPDATA%\REFramework\DevilMayCry5\`.

Полный дамп типов с методами делается так: меню REFramework → DeveloperTools → ObjectExplorer → кнопка **Dump il2cpp json Only**. Получится файл `il2cpp_dump.json`. Затем:

```
python tools/find_damage_methods.py <путь>\il2cpp_dump.json --json damage_methods.json
```

Скрипт выведет все методы, которые принимают `app.HitController.DamageInfo`. Это даст реальные имена методов без второго игрока.

## Гипотезы, которые нужно проверить в игре

Номера отражают важность.

1. **H1. PvP-удар обрабатывается на машине жертвы.** Мод меняет только удары, где жертва — локальный игрок (`pipeline.lua`, `evaluate`). Но `pvp2` в трейнере подменяет роль фантома, поэтому удар может обрабатываться на машине *атакующего*, по фантому. Как проверить: в бою вдвоём сравнить логи обеих машин. Если у жертвы нет `[PvP]`, а у атакующего есть `[out]` с реакцией, мод нужно переделать: менять удар на стороне атакующего (запись `[out]` тогда становится точкой исправления).
2. **H2. Найденные методы видят урон по локальному игроку.** Проверяется в одиночку по `other hits on you` (см. план, шаг 2).
3. **H3. `DamageInfo` — ссылочный объект.** Если нет, в статусе растёт `unmanaged`, и тогда менять его через поля нельзя.
4. **H4. Атакующий определяется правильно.** Определение идёт через `players.lua` `owner_of`. Проверка: в логе у атакующего нет `?`, а у ударов снарядов, теней V и Doppelganger указан верный владелец.
5. **H5. Удалённый игрок находится через `PlayerManager` / `NetworkCharacterManager`.** Проверка: `remote players: 1` в статусе.
6. **H6. Смысл полей.** Предполагается: `MinimumDamageCount` ограничивает лёгкие реакции, `DamageTypeLean/Blown` — это варианты реакции при порогах, `HitBackZ` — дальность отброса, а пороги лежат в `CharCommonParam`.
7. **H7. Подмена `DamageType` и `DamageActType` не ломает анимации игрока.** Есть защита: `remap_unknown_acts` и таблица конвертации.

## План для сессии на ПК

1. **Подготовка.**
   - Найти папку игры. По умолчанию это `C:\Program Files (x86)\Steam\steamapps\common\Devil May Cry 5`; другие библиотеки Steam перечислены в `steamapps\libraryfolders.vdf`.
   - Убедиться, что есть `dinput8.dll` (REFramework) и стоят оба трейнера.
   - Скопировать мод: `Copy-Item -Recurse -Force .\reframework\autorun\* "<игра>\reframework\autorun\"`. Файл `reframework\data\DMC5_PvPFix\config.json` пользователя не затирать.
2. **Одиночная проверка (нужен один человек).**
   - Пользователь запускает миссию и включает в меню мода **Observe only** и Activation = **Always**.
   - Его бьют враги, затем он нажимает **Dump methods** и **Save hit log**.
   - Сессия читает `re2_framework_log.txt` (строки `[DMC5 PvP Fix]`, `installed N/M`), `methods_dump.json` и `hit_log.json`.
   - Ожидается: хуков больше 0, `other hits on you` растёт, в логе атакующий — враг, жертва — «(you)». Так проверяются H2–H4 без второго игрока.
3. **Дамп il2cpp.** Сделать `il2cpp_dump.json` и прогнать `tools/find_damage_methods.py`. Сравнить с хуками мода, а нужные сигнатуры закрепить в `discovery.lua` (добавить типы или явный список).
4. **Бой вдвоём.** Мод стоит у обоих, PVP в трейнере SSSiyan включён у обоих.
   - Сначала **Observe only**, затем **Recommended**.
   - Собрать `hit_log.json` с **обеих** машин: так проверяется H1.
   - Проверить по списку из README: микростаггеры, подбросы, Stinger, Buster/Snatch, DT, призывы V, гард и Royal Guard.
5. **Итерации.** Править код, добавлять тест в `tests/test_pvp.lua` под каждое найденное поведение и прогонять `python3 tests/run_tests.py`. Коммит в эту же ветку.

Сама сессия не может играть. Действия в игре делает пользователь, а сессия устанавливает мод, читает логи и дампы и правит код.

## Правила репозитория

- Работать в ветке `claude/dmc5-pvp-multiplayer-mod-c1cpi9`. PR не создавать без просьбы пользователя.
- Не добавлять идентификаторы моделей в код и коммиты. Личные данные пользователя никуда не отправлять.
