# Aider + LiteLLM Router (мультипровайдерный fallback)

Локальный OpenAI-совместимый роутер LiteLLM (`http://127.0.0.1:4000/v1`), через который Aider работает с несколькими бесплатными провайдерами. При ошибке/лимите (429, 402, 403 и т.п.) запрос автоматически уходит на следующую модель по цепочке.

## Что уже установлено

- `.venv` — `litellm[proxy]` 1.115.0 (роутер)
- `aider-venv` — `aider-chat` 0.86.2 (Aider)
- `launch-aider.ps1` — лаунчер для ярлыка `Aider` на рабочем столе (выбор папки, автозапуск роутера, запуск Aider)
- Python 3.12.4, git
- Два отдельных venv нужны потому, что `aider-chat` жёстко требует `litellm==1.81.10`, что несовместимо с `litellm[proxy]` 1.115.0.

## Быстрый старт

1. Файл `.env` уже создан локально (в git не попадает). На новой машине скопируйте `.env.example` в `.env` и заполните ключи.
2. Ограничьте доступ к `.env` (рекомендуется):
   ```powershell
   icacls .env /inheritance:r /grant:r "$($env:USERDOMAIN)\$($env:USERNAME):F"
   ```
3. Запустите роутер в отдельном окне PowerShell:
   ```powershell
   cd C:\Users\Work\llm-router
   .\start-router.ps1
   ```
   Если PowerShell блокирует скрипты:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\start-router.ps1
   ```
   Первый старт занимает ~1–2 минуты (холодный старт может доходить до ~90 секунд). Дождитесь строки `Uvicorn running on http://127.0.0.1:4000`.
   Сообщения `ERROR ... ui_static.py ... Admin UI` можно игнорировать: это отсутствующая статика веб-интерфейса, на работу API она не влияет.

4. Во втором окне запустите Aider:
   ```powershell
   cd C:\Users\Work\llm-router
   .\start-aider.ps1
   ```
   По умолчанию используется:
   - модель-алиас `coder` (Groq qwen3.8-27b + вся цепочка fallback);
   - рабочая папка `C:\Users\Work\aider-workspace` (создаётся и инициализируется как git-репозиторий при необходимости).

   **Контекст и проверки.** По умолчанию Aider больше не загружает все файлы проекта: он видит repo map, читает `AGENTS.md` (если есть) и получает нужные файлы точечно через `/add` и `/read-only`. Если в проекте есть `.aider.conf.yml`, Aider сам подхватывает `AGENTS.md`, auto-lint, auto-test и восстановление истории. Для ClipMaker check-скрипт: `scripts\check.ps1`.

   Старое поведение автозагрузки доступно явно:
   ```powershell
   .\start-aider.ps1 -AutoFiles                # загрузить все текстовые файлы editable
   .\start-aider.ps1 -AutoFilesReadOnly        # загрузить все, но только для чтения
   .\start-aider.ps1 -NoAutoFiles              # запретить автозагрузку (по умолчанию и так выключена)
   .\start-aider.ps1 -AutoFiles -MaxAutoFiles 100 -MaxFileKB 300
   ```
   В автозагрузке пропускаются `.git`, `node_modules`, `.venv`, `venv`, `dist/build`, бинарники, lock-файлы, файлы больше 200 КБ, `.env`, `AGENTS.md`, `.aider*` и файлы с секретами. Если проект большой, лучше запускать Aider с `-Workspace <папка_проекта>` и добавлять нужные файлы через `/add путь\к\файлу` (поддерживаются маски, например `/add src/*.py`) или `/read-only`.

   **Новые возможности запуска:**
   ```powershell
   .\start-aider.ps1 -Workspace D:\myproject -Model coder
   .\start-aider.ps1 -Mode code                 # обычные правки (diff) — по умолчанию
   .\start-aider.ps1 -Mode plan                 # architect: план + editor-model
   .\start-aider.ps1 -Mode plan -EditorModel coder
   .\start-aider.ps1 -Mode ask                  # только вопросы/чтение, без правок
   .\start-aider.ps1 -AutoCommits               # включить auto-commits Aider (осторожно)
   .\start-aider.ps1 -AutoYes                   # авто-подтверждение команд (осторожно)
   .\start-aider.ps1 -Model coder -AiderArgs '--message','Создай main.py'
   ```
   По умолчанию: `--restore-chat-history` (продолжать прошлый чат), `--weak-model openai/groq-gpt-oss-20b` (дешёвые служебные задачи), `--dark-mode --pretty --notifications`, `--no-auto-commits`; для Python-файлов работает auto-lint, а при наличии `scripts\check.ps1` или `.aider.conf.yml` — auto-test.
   Для коммитов Aider нужен настроенный git identity:
   ```powershell
   git config --global user.name "Ваше Имя"
   git config --global user.email "you@example.com"
   ```

## Запуск с рабочего стола (ярлык Aider)

На рабочем столе создан ярлык `Aider` (`C:\Users\Work\Desktop\Aider.lnk`), который запускает `launch-aider.ps1`:

1. Двойной клик по ярлыку `Aider`.
2. В диалоге выберите папку проекта (запоминается последняя выбранная; при отмене ничего не запускается).
3. Лаунчер сам проверит роутер на `127.0.0.1:4000` и, если он не запущен, стартует его скрыто в фоне (первый старт 1–2 минуты, ожидание до 180 секунд).
4. После готовности роутера в этом же окне откроется Aider для выбранной папки: модель `coder` (Groq + вся цепочка fallback), точечный контекст, `AGENTS.md` read-only, auto-lint/test и восстановление истории.

### Aider Machine: работа во всей машине

На рабочем столе есть отдельные ярлыки:
- `Aider Machine.lnk` — вся машина, права текущего пользователя, `-AutoYes`.
- `Aider Machine Admin.lnk` — то же, но с запросом UAC и правами администратора (для `winget`, установки в системные папки, служб).

Как это устроено:
- Aider запускается с cwd `C:\`, `--no-git`, `--map-tokens 0` (без сканирования всего диска и без git).
- Автозагрузка файлов отключена; история чата хранится в `%LOCALAPPDATA%\AiderMachine`.
- Модель читает файлы через `/read-only C:\путь\файл` и редактирует явно добавленные файлы через `/add C:\путь\файл` (только внутри `C:\`; для другого диска — `-MachineRoot D:\`).
- Команды выполняются из `C:\`: можно запускать `winget`, `pip`, скрипты, проверять `--version`, тесты и т.д.
- `-AutoYes` автоматически подтверждает предложенные моделью shell-команды и правки. Это удобно, но опасно: нет git и `/undo`, изменения применяются сразу. Перед рискованными действиями делайте резервную копию.
- Инструкции для режима всей машины: `C:\Users\Work\llm-router\AGENTS.machine.md` (подключается read-only автоматически).

Запуск из консоли:
```powershell
.\launch-aider-machine.ps1 -AutoYes              # права пользователя
.\launch-aider-machine.ps1 -Admin -AutoYes       # через UAC, администратор
.\start-aider.ps1 -Machine -AutoYes              # напрямую, без лаунчера
.\start-aider.ps1 -Machine -MachineRoot D:\ -AutoYes
```

Роутер продолжает работать скрыто и после закрытия Aider; следующие запуски ярлыка подключаются к нему сразу. Логи скрытого роутера: `router.out.log` и `router.err.log` в папке проекта. Если нужно применить изменения `.env` или перезапустить роутер, остановите процесс на порту 4000:

```powershell
Stop-Process -Id (Get-NetTCPConnection -LocalPort 4000 -State Listen).OwningProcess -Force
```

## Провайдеры и текущий статус

| Провайдер | Алиасы в роутере | Модели | Статус |
|---|---|---|---|
| Groq | `coder` (primary), `groq-gpt-oss-120b`, `groq-gpt-oss-20b` | `qwen/qwen3.8-27b`, `openai/gpt-oss-120b`, `openai/gpt-oss-20b` | Работает через локальный прокси; напрямую из региона возвращает 403 |
| Cloudflare Workers AI | `cf-qwen3.8-27b`, `cf-gpt-oss-120b`, `cf-qwen-coder-32b`, `cf-glm-4.7-flash` | модели `@cf/...` | Работает напрямую, бесплатный дневной лимит |
| Pollinations | `pollinations-codex`, `pollinations-deepseek`, `pollinations-nano` | `openai/gpt-5.3-codex`, `deepseek/deepseek-v4.1-flash-1017`, `openai/gpt-5.4-nano` | Работает (OpenAI-совместимый `https://gen.pollinations.ai/v1`, ключ `sk_`) |
| OpenRouter | `or-gemma-4-31b`, `or-nemotron-lightning`, `or-nemotron-super-vl`, `or-flint` | бесплатные `:free` модели | Работает через прокси; `:free` иногда отвечают 429 |
| Z.AI | `zai-glm-4.7`, `zai-glm-5.3-flash` | `glm-4.7`, `glm-5.3-flash` | Добавлен. Сейчас 429: `Insufficient balance or no resource package` |
| SambaNova | `samba-gpt-oss-120b`, `samba-glm-5.3`, `samba-minimax-m3.1-flash` | `gpt-oss-120b`, `GLM-5.3`, `MiniMax-M3.1-Flash` | Добавлен. Сейчас 402: требуется платёжный метод/баланс |
| Cohere | `cohere-command-a` | `command-a-plus-05-2026` | Добавлен. Сейчас 403 от сети/региона (HTML 403 Forbidden) |
| Hugging Face | `hf-deepseek-v4.1-flash`, `hf-qwen3-coder-next` | `deepseek-ai/DeepSeek-V4.1-Flash-1214`, `Qwen/Qwen3-Coder-Next` | Добавлен. Токен fine-grained без права «Make calls to Inference Providers» — включите право в настройках токена |
| Gemini / Mistral | — | — | Ключей не найдено в исходном файле ключей; при необходимости добавьте ключи и модели в `config.yaml` |

Все провайдеры добавлены в `config.yaml`. Нерабочие сейчас модели стоят в конце цепочки fallback и при ошибке автоматически переключаются на рабочие.

## Цепочка fallback для `coder`

1. `coder` — Groq `qwen/qwen3.8-27b`
2. Cloudflare: `cf-qwen3.8-27b` → `cf-gpt-oss-120b` → `cf-qwen-coder-32b` → `cf-glm-4.7-flash`
3. Pollinations: `pollinations-codex` → `pollinations-deepseek` → `pollinations-nano`
4. OpenRouter: `or-gemma-4-31b` → `or-nemotron-lightning` → `or-nemotron-super-vl` → `or-flint`
5. Groq другие модели: `groq-gpt-oss-120b` → `groq-gpt-oss-20b`
6. Z.AI: `zai-glm-4.7` → `zai-glm-5.3-flash`
7. SambaNova: `samba-gpt-oss-120b` → `samba-glm-5.3` → `samba-minimax-m3.1-flash`
8. Cohere: `cohere-command-a`
9. Hugging Face: `hf-deepseek-v4.1-flash` → `hf-qwen3-coder-next`

Для ручного выбора конкретных провайдеров (`-Model cf-qwen3.8-27b`, `-Model pollinations-codex`, `-Model zai-glm-4.7` и т.д.) в конфиге также заданы резервные цепочки. Параметры роутера: `num_retries: 0`, `cooldown_time: 30`, `request_timeout: 600`, `drop_params: true`.

## Прокси и tiktoken

- `start-router.ps1` проверяет локальный прокси `http://127.0.0.1:10809` (по умолчанию). Если порт открыт — выставляет `HTTP_PROXY`/`HTTPS_PROXY` для процесса роутера; если закрыт — работает напрямую и предупреждает, что Groq/OpenRouter/Cohere могут вернуть 403.
- Свой адрес прокси можно задать в `.env`: `LLM_ROUTER_PROXY=http://127.0.0.1:10809`.
- Если смените регион и прокси станет не нужен — просто не запускайте прокси или замените `LLM_ROUTER_PROXY`; скрипт сам определит доступность.
- `NO_PROXY` включает `127.0.0.1,localhost` и `openaipublic.blob.core.windows.net` (загрузка словарей tiktoken не должна идти через прокси, иначе SSL EOF). Кэш tiktoken хранится в `.tiktoken-cache`.

## Установка с нуля (для справки)

В PowerShell:
```powershell
cd C:\Users\Work\llm-router
$env:NO_PROXY='*'
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install --upgrade pip -i https://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com
.\.venv\Scripts\python.exe -m pip install "litellm[proxy]" -i https://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com

python -m venv aider-venv
.\aider-venv\Scripts\python.exe -m pip install aider-chat -i https://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com
```
`NO_PROXY='*'` на время установки нужен из-за системного прокси, который ломает SSL у pip. Зеркало Aliyun можно заменить на обычный PyPI, если прямой доступ работает. `aider-chat` ставится в отдельный `aider-venv` и притягивает туда свой `litellm==1.81.10` — это нормально.

## Проверка работы

```powershell
curl.exe -s --noproxy "*" http://127.0.0.1:4000/health/liveliness
curl.exe -s --noproxy "*" -H "Authorization: Bearer <LITELLM_MASTER_KEY>" http://127.0.0.1:4000/v1/models
curl.exe --noproxy "*" http://127.0.0.1:4000/v1/chat/completions `
  -H "Authorization: Bearer <LITELLM_MASTER_KEY>" -H "Content-Type: application/json" `
  -d "{\"model\":\"coder\",\"messages\":[{\"role\":\"user\",\"content\":\"Say OK\"}]}"
```

Проверено: `/health/liveliness` → 200, `/v1/models` отдаёт 22 алиаса, `coder` отвечает, fallback с Z.AI/Cohere/SambaNova/HF автоматически уходит на Cloudflare, стриминг работает, Aider через роутер создаёт и редактирует файлы.

## Безопасность

- Репозиторий публичный. `.env`, `keys/`, `.venv/`, `aider-venv/`, логи, `.tiktoken-cache/` и рабочая папка Aider исключены через `.gitignore`.
- Никогда не коммитьте `.env` и файлы из `keys/`. В исходном файле с ключами также есть посторонние личные секреты (хостинг, биржи и т.п.) — не пересылайте и не публикуйте его.
- Ключи из `.env` передаются провайдерам только роутером; Aider видит только `LITELLM_MASTER_KEY`.

## Если что-то не работает

- **Долгий старт роутера** — первый запуск 30–60 секунд, это нормально (импорт LiteLLM и инициализация Router).
- **ERROR ui_static.py / Admin UI** — не критично, веб-интерфейс не используется; API работает.
- **Порт 4000 занят** — найдите процесс (`Get-NetTCPConnection -LocalPort 4000`) или запустите оба скрипта с другим портом: `.\start-router.ps1 -Port 4001` и `.\start-aider.ps1 -Port 4001`.
- **403 у Groq/OpenRouter/Cohere** — проверьте, что локальный прокси запущен и порт совпадает с `LLM_ROUTER_PROXY`; при смене региона прокси можно отключить.
- **402 SambaNova / 429 Z.AI** — вопросы баланса/пакета на стороне аккаунта; пока они просто работают как последние fallback-звенья.
- **403 Hugging Face** — включите право «Make calls to Inference Providers» у токена или создайте новый токен с этим правом.
- **Aider пишет `Can't initialize prompt toolkit`** — это только в неинтерактивном запуске (без консоли); в обычном окне PowerShell работает интерактивный режим.
- **Aider не знает модель `coder`** — это нормально для кастомного алиаса; предупреждения скрыты параметром `--no-show-model-warnings`, контекст и лимиты Aider оценивает сам.
- **Aider просит «добавить файлы в чат»** — `start-aider.ps1` теперь сам подключает текстовые файлы из `-Workspace` при старте (см. «Автозагрузка файлов»). Если проект лежит в другой папке, укажите её: `.\start-aider.ps1 -Workspace D:\myproject`. Внутри Aider можно вручную управлять составом: `/add путь`, `/add src/*.py`, `/drop путь`, `/read-only путь`.
- **UnicodeEncodeError при ручном запуске litellm** — задайте `$env:PYTHONIOENCODING='utf-8'` и `$env:PYTHONUTF8='1'` (в `start-router.ps1` уже задано).
