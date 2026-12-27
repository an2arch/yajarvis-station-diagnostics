local function inspect(section, args, context)
  if context then return { error = "Диагностика доступна из диалога с ассистентом." } end
  if type(jarvis.station_diagnostics) ~= "function" then
    return { error = "Установите сборку YaJarvis с поддержкой диагностики станции." }
  end

  args = args or {}
  return jarvis.station_diagnostics(section, args.source, args.limit)
end

local active_attempt, previous_attempt
local active_profile, last_event_ms

local sources = {
  ["слово"] = "wake_word",
  ["кнопка"] = "button",
  ["кнопка в настройках"] = "button",
}

local endings = {
  idle = "Таймаут ожидания",
  single_reply = "Один ответ",
  stop = "Остановлен",
  alice = "Передан Алисе",
  command = "Обработан как команда",
  error = "Ошибка",
  false_wake = "Ложное срабатывание",
}

local function note_attempt(ev)
  local ts = ev.ts
  if type(ts) ~= "number" or ts < 0 or (last_event_ms and ts < last_event_ms) then return end

  if ev.type == "dialog.listening" then
    local source = sources[ev.source]
    if source or (ev.source == "ready" and not active_attempt) then
      if active_attempt then
        active_attempt.status = "unknown"
        previous_attempt = active_attempt
      end
      active_attempt = { started_at_ms = ts, source = source or "unknown", status = "active" }
      if source == "wake_word" and type(ev.prob) == "number" and ev.prob >= 0 and ev.prob <= 1 then
        active_attempt.wake_confidence_pct = math.floor(ev.prob * 100 + 0.5)
      end
      active_profile = ev.profile
      last_event_ms = ts
    end
  end

  local attempt = active_attempt
  if not attempt or ev.profile ~= active_profile then return end
  local elapsed = ts - attempt.started_at_ms
  if ev.type == "dialog.listening" and ev.source == "ready" then
    attempt.ready_ms = attempt.ready_ms or elapsed
  elseif ev.type == "dialog.thinking" and type(ev.text) == "string" and ev.text:find("%S") then
    -- «Думаю» без текста бывает при открытии соединения.
    attempt.transcript_seen_ms = attempt.transcript_seen_ms or elapsed
  elseif ev.type == "dialog.speaking_start" then
    attempt.reply_started_ms = attempt.reply_started_ms or elapsed
  elseif ev.type == "dialog.speaking_end" and attempt.reply_started_ms then
    attempt.reply_ended_ms = elapsed
    attempt.reply_interrupted = ev.interrupted == true
  elseif ev.type == "dialog.ended" then
    attempt.status = "ended"
    attempt.reason = endings[ev.reason] and ev.reason or "unknown"
    attempt.duration_ms = elapsed
    previous_attempt, active_attempt = attempt, nil
    active_profile = nil
  else
    return
  end
  last_event_ms = ts
end

local function attempt_message(attempt)
  if not attempt then return "После запуска плагина голосовых попыток пока не зафиксировано." end
  local parts = {
    ({ wake_word = "Активация словом", button = "Запуск кнопкой" })[attempt.source] or "Источник запуска неизвестен",
    attempt.ready_ms and "Готовность подтверждена" or "Готовность не подтверждена",
    attempt.transcript_seen_ms and "Получено событие с расшифровкой" or "Расшифровка не подтверждена",
    attempt.reply_started_ms and string.format("Озвучка началась через %.1f с", attempt.reply_started_ms / 1000)
      or "Начало озвучки не подтверждено",
  }
  if attempt.wake_confidence_pct then
    table.insert(parts, 2, string.format("Оценка распознавателя: %d%%", attempt.wake_confidence_pct))
  end
  if attempt.reply_interrupted then
    parts[#parts + 1] = "Озвучка прервана"
  elseif attempt.reply_ended_ms then
    parts[#parts + 1] = "Зафиксирован конец озвучки"
  end
  parts[#parts + 1] = attempt.status == "active" and "Диалог идёт"
    or endings[attempt.reason] or "Причина завершения неизвестна"
  return table.concat(parts, ". ") .. "."
end

local time_requests = {
  ["который час"] = true,
  ["сколько времени"] = true,
  ["сколько сейчас времени"] = true,
  ["скажи текущее время"] = true,
  ["какое сейчас время"] = true,
}

local function current_time()
  local timezone = jarvis.info.timezone
  local moscow = timezone == "Europe/Moscow" or timezone == "W-SU"
  local offset_minutes = moscow and 180 or 0
  local minutes = (math.floor(jarvis.now() / 60000) + offset_minutes) % 1440
  return string.format("Сейчас %02d:%02d %s.", minutes // 60, minutes % 60,
    moscow and "по московскому времени" or "по UTC")
end

return {
  on_event = note_attempt,
  command = function(text)
    if time_requests[text] then return current_time() end
  end,
  panel_action = function(req)
    if req.action == "last-voice-attempt" then
      return { message = attempt_message(active_attempt or previous_attempt) }
    end
  end,
  init = function()
    if type(jarvis.station_diagnostics) == "function" then
      jarvis.status("Готов к диагностике")
    else
      jarvis.status("Разбор попыток доступен. Для состояния и журналов нужен API диагностики")
    end
  end,
  tools = {
    {
      name = "station_current_time",
      description = "Называет текущее время по часам станции. Вызывай для вопросов «Который час?» и «Сколько времени?». Сохраняй часовой пояс из ответа. Для других городов этот инструмент не подходит.",
      parameters = { type = "object", properties = {} },
      handler = current_time,
    },
    {
      name = "station_diagnostic_voice_attempt",
      description = "По просьбе пользователя разбирает предыдущую голосовую попытку, если новая уже идёт. Возвращает подтверждённые этапы по событиям, времена в миллисекундах от начала, оценку уверенности распознавателя слова в процентах и причину завершения. Оценка сама по себе не доказывает, что срабатывание было верным или ложным. Если данных о распознавании или звуке нет, сообщи об этом без предположений.",
      parameters = { type = "object", properties = {} },
      handler = function(_, context)
        if context then return { error = "Диагностика доступна из диалога с ассистентом." } end
        local attempt = previous_attempt or active_attempt
        return { attempt_available = attempt ~= nil, attempt = attempt, summary = attempt_message(attempt) }
      end,
    },
    {
      name = "station_diagnostic_status",
      description = "По просьбе пользователя проверяет состояние станции: микрофон, приём аудио, активацию, буфер начала фразы, память, диск и запущенные плагины.",
      parameters = { type = "object", properties = {} },
      handler = function(args, context) return inspect("status", args, context) end,
    },
    {
      name = "station_diagnostic_settings",
      description = "По просьбе пользователя смотрит активный голосовой профиль, режим Live или Classic, используемые STT, LLM и TTS, настройки микрофона и активации.",
      parameters = { type = "object", properties = {} },
      handler = function(args, context) return inspect("settings", args, context) end,
    },
    {
      name = "station_diagnostic_logs",
      description = "По просьбе пользователя ищет недавние события в журнале. jarvis — активация, микрофон, STT и провайдеры, alice — штатная Алиса, media — штатное аудио. Возвращает коды новых событий первыми, время указывай лишь если оно есть. Пустая выборка и общие коды error/timeout сами по себе не устанавливают причину.",
      parameters = {
        type = "object",
        properties = {
          source = { type = "string", enum = { "jarvis", "alice", "media" } },
          limit = { type = "integer", minimum = 1, maximum = 25 },
        },
      },
      handler = function(args, context) return inspect("logs", args, context) end,
    },
  },
}
