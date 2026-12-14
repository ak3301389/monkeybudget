# ПАСПОРТ ПРОЕКТА «Домашняя бухгалтерия» (`home_budget`)

Собран по фактической структуре `lib/` и `android/app/src/main/`. Секреты (`lib/config.dart`) не читались.

**Базовое:** Flutter-приложение (Android + Web), версия `4.15.1+188`, Firebase-проект `myhomebuh-cc76a`, Hosting target `monkeybudget` (`build/web`), домены из скриптов: `https://monkeybudget.web.app` и `https://budget.dedars.ru`. Локальное хранилище — `SharedPreferences` (JSON-строки), облако — Firestore, авторизация — анонимная + Google.

---

## 1. Экраны (`lib/screens/` + `lib/splash_screen.dart`)

| Файл (строк) | Класс | Назначение |
|---|---|---|
| `splash_screen.dart` (103) | `SplashScreen` | Заставка 2 с, версия через `package_info_plus`, вход по биометрии/отпечатку (`local_auth`) с fallback на PIN-диалог (`prefs['pin_code']`, 4 цифры), затем `pushReplacementNamed('/home')`. |
| `home_screen.dart` (2980) | `HomeScreen` + `PickedPush`, `_PushPickerSheet`, `_SmsPickerSheet` | **Монолитный центр приложения**: держит всё состояние (счета, операции, категории, платежи, валюта, тема), `NavigationBar` на 5 вкладок (`Операции / Счета / Платежи / Категории / Настройки`), AppBar с переключателем темы и иконкой `pie_chart` → `StatsScreen`. Содержит все CRUD-колбэки, диалоги дохода/расхода/перевода/счёта/платежа, калькулятор суммы, QR-сканер, выбор из SMS/push, обработку «Оплатить сейчас» и откат, автосинк с Firebase, локальные автобэкапы, напоминания о платежах, проверку обновлений; после смены `buildNumber` (обновление APK) — напоминание перепроверить доступ к уведомлениям для нативного перехвата push. |
| `transactions_screen.dart` (943) | `TransactionsScreen` | Список операций: сводные карточки (доходы/расходы/переводы в мультивалюте), фильтры (тип / категория / счёт / диапазон дат), карточки с иконками счетов, свайп-удаление (`Dismissible`), bottom-sheet действий (редактировать / дублировать / удалить), диалоги правки и дублирования. |
| `accounts_screen.dart` (566) | `AccountsScreen` | Список счетов с drag-reorder, карточки debit/credit, итоги: `_getDebitTotals()` (сумма балансов не-кредитных) и `_getCreditDebts()` (**долг = `creditLimit - balance`**), добавление/правка/удаление, меню действий. |
| `payments_screen.dart` (2091) | `PaymentsScreen` | Два таба: `Ближайшие` и `График`. Группировка по `seriesId ?? id`, карточки серий с меню (`edit_series` / `delete_series`), карточки платежей, подтверждение «Оплатить/Зачислить», правка одного платежа и всей серии (пересоздание графика), поддержка кросс-валютных переводов (`toAmount`), иконки банков (`_buildSmallAccountIcon`), импорт платежей из JSON через `file_picker`; итоговые суммы таблицы платежей считаются с учётом комиссий. |
| `payment_schedule.dart` (109) | `PaymentSchedule` | Генератор графика: `fromPattern(startDate, frequency, interval, dayOfWeek, dayOfMonth, count)`, частоты `once/daily/weekly/biweekly/monthly/yearly`, `_clampDayToMonth` (31 янв + 1 мес → 28/29 фев), фиксированный день месяца, `advance()`, `nextDate`, `isComplete`, JSON-сериализация. |
| `categories_screen.dart` (689) | `CategoriesScreen` | Три блока: расходные, доходные и переводные категории + подкатегории; добавление/правка/удаление с подтверждением, выбор иконки и цвета. |
| `stats_screen.dart` (528) | `StatsScreen` | Аналитика: фильтр `month / lastMonth / year / all / custom` (`DateTimeRange`), суммы доходов/расходов, разбивка «категория → подкатегория → суммы по валютам», сортировка (`_sortCategories`), плитки категорий. Графиков `fl_chart` внутри нет (пакет подключён, но экран на плитках/списках). |
| `scanner_screen.dart` (31) | `ScannerScreen` | Тонкая обёртка над `mobile_scanner` (камера → строка QR). |
| `settings_screen.dart` (1262) | `SettingsScreen` | Вход через Google, уведомления, валюта по умолчанию, перехват push (мастер-тумблер, доступ к уведомлениям, накопленные события, диагностика, банки для перехвата: добавление/правка/удаление, счета и счёт по умолчанию), Firebase (сохранить/восстановить/код синхронизации), переключатель входа по биометрии/отпечатку (настройка PIN-кода удалена), бэкап в файл/из файла, очистка всех данных, «О приложении» + история версий. Весь блок перехвата push скрыт в Web-версии (`if (!kIsWeb)`). |

Ветки навигации в `HomeScreen`: `0 TransactionsScreen`, `1 AccountsScreen` (+ FAB), `2 PaymentsScreen`, `3 CategoriesScreen`, `else SettingsScreen`; `StatsScreen` — отдельный route по иконке в AppBar.

---

## 2. Сервисы (`lib/services/`), модели, виджеты, утилиты

### Сервисы
| Файл (строк) | Класс | Роль |
|---|---|---|
| `storage_service.dart` (356) | `StorageService(prefs)` | Всё локальное хранилище: `save/loadAccounts`, `Transactions`, `expense/incomeCategories`, `expense/incomeSubcategories`, `RecurringPayments`, `Payments`, `getCurrency/setCurrency`, `getShowNotifications`, `getIsDarkMode`, `exportAllData()` (JSON-строка всего), `importAllData()` (через очередь операций `_collectImportOperations` → `apply()`), `clearAll()`, `last_account_id`, `last_category`, generic `getString/setString`. Битый JSON → пустой список (без падения). |
| `backup_service.dart` (392) | `BackupService` | `saveToPhone()` (пишет `backup_<ms>.json` в `/storage/emulated/0/Download`, фолбэк — external/documents), `saveToFirebase()` (`users/{uid}/data/backup` + зеркало `sync_codes/{code}`), `_generateSyncCode()`, `restoreFromFirebase()`, `restoreByCode(code)`, `restoreFromFile(path)`, `getSyncCode()`, `getCloudUpdatedAt()`, `_applyCloudData()`; анонимный пользователь (`uid = 'anonymous'`) не пишет в облако. |
| `bank_registry_service.dart` (173) | `BankRegistryService` (singleton) | Реестр банков в `prefs['user_banks']` (`List<BankConfig>`), `load/save/add/remove/find`, `static iconFor(package)`, `migrateFromOldKBanks()` (одноразовый перенос захардкоженного `kBankPackages`), пишет `bank_registry_packages` (его читает Kotlin-фильтр как `flutter.bank_registry_packages`). |
| `bank_account_resolver.dart` (133) | `AccountOption`, `ResolvedAccount`, `BankAccountResolver` | Сопоставление «банк → счёт»: `resolve()`, `remember()`, `forget()`, хранит карту в prefs; отдаёт `candidates/alternatives`, `hasChoice` — для чипсов выбора счёта в диалоге. |
| `push_listener_service.dart` (681) | `PushEvent`, `PushDebugEntry`, `PushListenerService` (singleton) | Перехват push: `hasPermission/ensurePermission`, `listen/stop`, `isListeningEnabled/resumeIfEnabled` (автозапуск из `main()`), `drainNativeRawPushes()` (читает буфер `native_raw_pushes`, пишет нативным префиксом `flutter.`), `_handleNativePush`, `_append` → `bank_pushes`, `load/clear` событий, диагностика `push_debug`, `enabledBanks/setBankEnabled`, `syncNativeFilter()`, канал `home_budget/push_keepalive` (`start/stop/openSettings/hasPermission`). Ключи: `bank_push_enabled`, `enabled_banks`, `bank_pushes`, `native_raw_pushes`, `push_debug`, `bank_registry_packages`. |
| `sms_parser_service.dart` (515) | `ParsedSms`, `SmsParserService`, `_PushAmount` | Разбор банковских SMS/push-текстов regex-ами: фильтр мусора (otp/pin/пароль/«никому не сообщайте»), паттерны дохода/расхода, извлечение суммы (в т.ч. форматы «перевод по СБП», «снижение»), даты/времени, чистая заметка; `query()` и `listen()` через `flutter_sms_inbox` + `permission_handler`. Используется и SMS-пикером, и push-парсером. |
| `notification_service.dart` (68) | `NotificationService` | `init()` (`flutter_local_notifications`, канал `recurring_payments`), `checkPayments(payments, accounts:)` — напоминания на сегодня/завтра, id = `hashCode & 0x7fffffff`. |
| `scanner_service.dart` (58) | `ScannerService` | Парсинг QR чека: JSON (`totalSum`/`sum`) либо regex по строке (`S=`, `sum`, `СУММА:`, `total`); возвращает `{amount, category:'Другое', items: []}`. |
| `update_service.dart` (129) | `UpdateService` | `checkForUpdate()` — GitHub Releases `latest`, парсинг тега `vX.Y.Z+N`, сравнение с текущей версией, поиск `.apk` в assets; `downloadAndInstall()` — скачивание (dio/`onProgress`) + установка через `open_filex`. |
| `app_icon_service.dart` (47) | `AppIconService` | Автоиконки банков: `MethodChannel('home_budget/app_icons').getAppIcon` → PNG 96×96 из `PackageManager`; кэш в памяти (`_cache`) + дедупликация параллельных вызовов (`_pending`); на Web всегда `null`. |
| `migration_service.dart` (15) | `MigrationService` | **Заглушка/no-op** (миграция отключена, новый формат — `Payment` с `seriesId`). |

### Модели (`lib/models.dart`, 594)
- `Account`: `id, name, type (cash/debit/credit), balance, creditLimit, bank, cardNumber, color, icon, iconPath?, order, currency`; `copyWith`, `toJson/fromJson`.
- `Category`: `name, iconName, color` (+ `IconData icon`); `SubCategory`: `name, parentName`.
- `Transaction`: `id, amount, category, subCategory?, isIncome, note, date, accountId, toAccountId?, isPlanned, plannedDate?, currency?, toAmount?`; `effectiveToAmount => toAmount ?? amount`; `copyWith`, JSON.
- `RecurringPayment` (legacy): частоты, `interval, dayOfWeek, dayOfMonth, startDate, nextDate, isActive`.
- `Payment` (**основной**): `id, seriesId? (null = разовый), name, amount, isIncome, category, subCategory?, fromAccountId, toAccountId, dueDate, status ('pending'|'paid'), paidAt?, frequency, interval, iconPath?, color?, toAmount?, transactionId?`; `effectiveToAmount`, `copyWith`, JSON.
- `BankConfig`: `packageName, bankName, accountNames, defaultIndex, iconPath`; `copyWith`, `fromJson`.
- Отдельного класса `PaymentSeries` нет — серия = набор `Payment` с общим `seriesId`.

### Виджеты и утилиты
- `widgets/bank_icon.dart` (55) — `BankIcon(iconPath, packageName, size)`: assets → нативная иконка через `AppIconService` (`Image.memory`, `gaplessPlayback`) → `Icons.account_balance`.
- `widgets/update_dialog.dart` (169) — `UpdateDialog`: прогресс загрузки APK, канал `app.update/lifecycle` (`closeAndRemoveTask`), `exit(0)`.
- `utils/money.dart` (146) — мультивалютность: `normalizeCurrency`, `currencySymbol`, `currencyName`, `formatMoneyFixed/formatMoney/formatMoneyShort`, `addToCurrencyTotals`, `mergeCurrencyTotals`, `formatCurrencyTotals`, `compareCurrencies`, `getAccountCurrency`, `getTransactionCurrency`, `getPaymentCurrency`.
- `config/feature_flags.dart` (6) — `const bool kSmsEnabled = false;` (SMS-парсер в коде, но скрыт в UI).
- `main.dart` (114) — инициализация Firebase (inline options), `NotificationService.init()`, `StorageService`, `BackupService`, `BankRegistryService.migrateFromOldKBanks()`, фоновый `PushListenerService.instance.resumeIfEnabled()`, `MaterialApp` (ru_RU, светлая/тёмная темы, `home: SplashScreen`, route `/home`).

---

## 3. Ключевые особенности логики

**Мультивалютность сквозная.** У счёта своя `currency`; операции/платежи могут иметь `currency` и `toAmount`; валютные итоги агрегируются `Map<String,double>` (`addToCurrencyTotals`) и печатаются `formatCurrencyTotals`. Кросс-валютный перевод: `toAmount` пересчитывается пропорционально при изменении суммы (`toAmount * newAmount / oldAmount`), в карточках показывается `from → to`.

**Счета и кредитки.** Типы `cash / debit / credit`. Кредитка: `balance` = доступный остаток, «Лимит» = `creditLimit`, «Долг» = `creditLimit - balance`. Итоговые карточки раздельные: дебетовые суммы и кредитные задолженности, каждая по валютам. Балансы меняются точечно через `_updateAccountBalance(delta)` при add/update/delete операции — включая обратные проводки при редактировании/удалении.

**Операции.** Три вида: доход, расход, перевод (`toAccountId != null`, категория типа transfer). Плановые (`isPlanned/plannedDate`). Дублирование операции, свайп-удаление, фильтры + сводка. Переводы исключаются из доходов/расходов аналитики, считаются отдельной суммой.

**Кредитные карты/платежи и таблица платежей.** `Payment` со `status pending|paid`, `paidAt`, `transactionId` (связь с операцией). Табы «Ближайшие» и «График»; во втором — группировка по `seriesId` (разовый платёж = серия из себя). Действия: оплатить (`_processPaymentNow` → создаёт `Transaction`, списывает/зачисляет с учётом `effectiveToAmount`, ставит `paid`, пишет `transactionId`), откатить (`_rollbackPaidPayment` — возвращает баланс и удаляет операцию), отменить, удалить один/все, править один/серию. Правка серии — пересоздание графика через `PaymentSchedule.fromPattern` (новый `seriesId` = timestamp, id = `seriesId_i`), корректно обрабатывается `once` (не превращается в серию). Регулярность: `once/daily/weekly/biweekly/monthly/yearly` + `interval`, фиксация дня месяца и clamp к концу месяца, 29 февраля → 28. Импорт из JSON-файла.

**Аналитика.** Периоды «Этот месяц / Прошлый месяц / Этот год / Всё / Свой период»; фильтрация по датам, группировка расходов и доходов по категориям и подкатегориям с суммами по валютам, сортировка категорий, суммирование мультивалютных значений (`_sumCurrencies`).

**Бэкапы и синхронизация.** (1) Файл `backup_<timestamp>.json` в `Download` (фолбэк — external/documents), восстановление через `file_picker`/`file_selector`. (2) При старте `HomeScreen` проверяет `Download` на `backup_*.json`, берёт самый свежий и предлагает восстановить. (3) Firestore: `users/{uid}/data/backup` + зеркало `sync_codes/{code}`; 6-символьный код синхронизации позволяет подтянуть данные на другом устройстве (`restoreByCode`). (4) Автосинк `_autoSync()`: ждёт `authStateChanges` (таймаут 3 с), при `has_unsynced_changes == 'true'` льёт в облако, затем пробует `restoreFromFirebase()` и перезагружает данные. (5) Google Sign-In в настройках (+ `FirebaseAuth`), анонимный режим запрещает облачную запись.

**Нативный перехват пушей (Android).** `BankNotificationListenerService : NotificationListenerService` — `onNotificationPosted` → `handle()`: фильтр по мастер-ключу (`bank_push_enabled`), по реестру (`bank_registry_packages`), склейка title/text, запись в JSON-буфер `native_raw_pushes` внутри `FlutterSharedPreferences`; отдельно пишет полный debug-лог. `PushKeepAliveService : Service` — foreground-служба типа `specialUse` (`stopWithTask="false"`), держит процесс живым после закрытия приложения, low-priority уведомление-якорь. Dart-сторона (`PushListenerService`) забирает буфер, парсит текст через `SmsParserService` (сумма, доход/расход, дата), кладёт в `bank_pushes`, `BankAccountResolver` подставляет счёт банка, UI (`_PushPickerSheet` в `HomeScreen`) предлагает превратить событие в операцию. Разрешение `BIND_NOTIFICATION_LISTENER_SERVICE` + ручной доступ «Доступ к уведомлениям» из настроек (`MainActivity.hasNotificationAccess/openNotificationAccessSettings`).

**Автоиконки банков.** `MainActivity.getAppIcon` → PNG 96×96 из установленного приложения банка; в Dart — `AppIconService` с кэшем в памяти, `BankIcon` выбирает: assets (`assets/icons/banks/`) → нативная иконка → стандартная. Это позволяет добавлять банк по одному `packageName` без картинки. Для перечисления установленных банков на Android 11+ в `AndroidManifest.xml` добавлен `<queries>` с intent-фильтром `ACTION_MAIN` (`CATEGORY_LAUNCHER`), иначе `PackageManager` не видит чужие пакеты; `AdaptiveIconDrawable` обрезается по кругу прямо в `MainActivity.kt` (иначе адаптивная иконка приходит с фоном/квадратом).

**Вход по биометрии/отпечатку.** Пакеты `local_auth` + `local_auth_android`; `MainActivity` наследует `FlutterFragmentActivity` (обязательное требование `BiometricPrompt`). В `settings_screen.dart` — переключатель биометрии, отдельная настройка PIN-кода из UI удалена (старый `prefs['pin_code']` остаётся как fallback). На заставке (`splash_screen.dart`) сначала запускается биометрия, при отказе/ошибке/отсутствии датчика — диалог PIN (4 цифры).

**Авто-ребинд слушателя уведомлений.** После обновления APK/перезагрузки Android отвязывает `NotificationListenerService`. В `BankNotificationListenerService.kt` вызывается `requestRebind()`, проверяется `isConnected`, и при подключении однократно подхватываются уже висящие `activeNotifications` (без ожидания новых пушей). `HomeScreen` дополнительно напоминает перепроверить доступ к уведомлениям после смены `buildNumber`.

**Комиссии в платежах.** `payments_screen.dart`: итоги таблицы платежей считают суммы с комиссией (основная сумма + комиссия), а не только по телу платежа.

**Прочее.** PIN — 4 цифры, хранится в `prefs['pin_code']` в открытом виде и используется только как fallback после биометрии. Тёмная тема — `prefs['isDarkMode']`, `HomeScreen` дергает `onThemeChanged` → перестройка `MaterialApp`. Обновления — GitHub Releases + внутриэкранный `UpdateDialog` с прогрессом и закрытием задачи. Напоминания — локальные уведомления + диалог «Предстоящие платежи» (сегодня/завтра).

**Заметные подводные камни (для аудита):** `HomeScreen` — 2980 строк монолита со всем состоянием; долг по кредитке вычисляется как `creditLimit - balance` (знак/семантика `balance` критична); PIN в plaintext (остался только как fallback после биометрии); авто-восстановление из самого свежего `backup_*` в `Download` может молча перезаписать данные; `stats_screen` без графиков; `kSmsEnabled = false`; `MigrationService` — no-op; `RecurringPayment` — легаси-модель (используется `Payment`); `AppIconService` кэш только в памяти; биометрия требует `FlutterFragmentActivity` (на `FlutterActivity` упадёт), перехват push в Web выключен.

---

## 4. Технический стек, скрипты, правила

**Стек (`pubspec.yaml`).** Dart SDK `>=3.0.0 <4.0.0`. Зависимости: `shared_preferences`, `firebase_core`, `cloud_firestore`, `firebase_auth`, `google_sign_in`, `flutter_local_notifications`, `intl`, `fl_chart`, `mobile_scanner`, `file_picker`, `file_selector`, `path_provider`, `http`, `dio`, `open_filex`, `package_info_plus`, `url_launcher`, `permission_handler`, `local_auth`, `local_auth_android`, `flutter_sms_inbox`, `flutter_localizations`; dev: `flutter_test`, `flutter_lints`. Ассеты: `version_history.txt`, `assets/icons/banks/`, иконка `assets/icon.png` (flutter_launcher_icons для android/ios/web).

**Android (`android/app/src/main/`).** `AndroidManifest.xml`: `INTERNET`, `REQUEST_INSTALL_PACKAGES`, `WRITE_EXTERNAL_STORAGE`, `CAMERA`, `READ_SMS`/`RECEIVE_SMS`, `POST_NOTIFICATIONS`, `WAKE_LOCK`, `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_SPECIAL_USE`; `MainActivity` (`singleTop`), сервисы `BankNotificationListenerService` (listener, `exported=false`) и `PushKeepAliveService` (`foregroundServiceType=specialUse`, subtype `keep push listener alive`). Kotlin-файлы: `MainActivity.kt` (каналы `home_budget/app_icons` → `getAppIcon`, `home_budget/push_keepalive` → `hasPermission/openSettings/start/stop`, `app.update/lifecycle` → `closeAndRemoveTask`), `BankNotificationListenerService.kt`, `PushKeepAliveService.kt`. Плюс `<queries>` с intent-фильтром `ACTION_MAIN` (`CATEGORY_LAUNCHER`) — без него на Android 11+ `PackageManager` не перечисляет установленные банки; `MainActivity` наследует `FlutterFragmentActivity` (требование `local_auth`/`BiometricPrompt`).

**Скрипты.**
- `build_and_version.bat` — главный релизный: читает/валидирует `version: X.Y.Z+N` в `pubspec.yaml`; спрашивает тип (`1 patch / 2 minor / 3 major / 4 build`) и комментарий; поднимает версию и build (всегда +1); пишет обратно UTF-8 без BOM и проверяет; **дописывает первой строкой** `version_history.txt` в формате `vX.Y.Z.N - комментарий`; `flutter build apk --release --no-tree-shake-icons`; копирует APK в `release\homebudget.vX.Y.Z.N.apk`; `flutter build web --release`; `firebase deploy --only hosting:monkeybudget`; `git add/commit/push`; `gh release create` с APK и заметками. Пути: `D:\flutter\bin\flutter.bat`, `C:\Users\33013\AppData\Roaming\npm\firebase.cmd`.
- `update_version.bat` — только инкремент build-номера (`X.Y.Z+N` → `+N+1`) с валидацией и записью в UTF-8 (без сборки).
- `deploy_web.bat` — web-сборка + деплой на hosting (в конце печатает `https://budget.dedars.ru`).
- `version_history.txt` — журнал версий (новые сверху), подключается как asset (экран «История версий»). Последние: `v4.15.1.188` — ветка 4.15.x: вход по биометрии/отпечатку (PIN убран из настроек, остался fallback), скрытие push-настроек в Web, авто-ребинд listener с подхватом `activeNotifications`, комиссии в итогах таблицы платежей, `<queries>` + круглая обрезка адаптивных иконок банков; до неё `v4.14.2.183 - push` …

**Правила работы (`.clinerules`).**
1. Не читать секреты: `lib/config.dart`, `google-services.json`, `key.properties`, `*.keystore/*.jks`.
2. Не сканировать `.dart_tool/`, `build/`, `release/`, `.firebase/`, `.git/`, `android/.gradle/`, `node_modules/`, `vendor/`, неиспользуемые платформы (`ios/`, `linux/`, `macos/`, `windows/`).
3. Не трогать черновик `lib/screens/__recurring_screen.dart` (на текущий момент в `lib/screens/` его нет).
4. Без прямого подтверждения не запускать `firebase deploy`, `flutter build`, `.bat/.ps1/.cmd/.sh/.exe` (особенно с `/S`).
5. Аудиты — кратко: только реальные баги, утечки подписок/памяти, ошибки Firestore и логики расчётов; без переписывания архитектуры.
6. Файловые операции — только внутри корня проекта; запрещены рекурсивные удаления по маскам/переменным; при неоднозначности — стоп и вопрос.

**Типовой цикл изменения:** правка `lib/**` → проверка версии/истории (при релизе — `build_and_version.bat`) → сборка APK/Web → деплой hosting → git push → GitHub Release (APK как asset для автообновления).