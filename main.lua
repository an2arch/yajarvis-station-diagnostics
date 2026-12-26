local function inspect(section, args, context)
  if context then return { error = "Диагностика доступна из диалога с ассистентом." } end
  if type(jarvis.station_diagnostics) ~= "function" then
    return { error = "Установите сборку YaJarvis с поддержкой диагностики станции." }
  end

  args = args or {}
  return jarvis.station_diagnostics(section, args.source, args.limit)
end

return {
  init = function()
    if type(jarvis.station_diagnostics) == "function" then
      jarvis.status("Готов к диагностике")
    else
      jarvis.status("Нужна сборка YaJarvis с API диагностики станции")
    end
  end,
  tools = {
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
