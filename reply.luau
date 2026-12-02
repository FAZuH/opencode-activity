--!strict
-- A question form's answer, as Rune's question dock builds it (`session-view` `dock::question`
-- `Dock::answer`): a typed answer wins over a picked one for text, a multi-select sends its picks
-- and any typed one, a yes/no sends a boolean and a number field its typed number. A required
-- field without an answer (or the only field) means there is nothing to send yet.

local model = require("./model")

local reply = {}

-- Picked option values and typed text, by field key.
export type Draft = {
    picks: { [string]: { string } },
    typed: { [string]: string },
}

function reply.emptyDraft(): Draft
    return { picks = {}, typed = {} }
end

local function trim(text: string): string
    return (string.gsub(string.gsub(text, "^%s+", ""), "%s+$", ""))
end

-- Whether a field takes typed text: free text, a text field that allows its own answer, a number.
function reply.typable(f: model.Field): boolean
    if f.kind == "number" then
        return true
    elseif f.kind == "text" then
        return f.custom or #f.options == 0
    elseif f.kind == "multi" then
        return f.custom
    end
    return false
end

-- The options a field offers to pick from: a yes/no's two, else its own.
function reply.options(f: model.Field, I18n: I18nService): { model.Option }
    if f.kind == "boolean" then
        return { { value = "true", label = I18n:T("answer.yes") }, { value = "false", label = I18n:T("answer.no") } }
    end
    return f.options
end

-- Whether a pick sends the form at once: a single field you answer with one pick.
function reply.instant(b: model.Question): boolean
    local f = b.fields[1]
    return #b.fields == 1 and f ~= nil and (f.kind == "boolean" or (f.kind == "text" and #f.options > 0))
end

function reply.picked(draft: Draft, key: string, value: string): boolean
    for _, v in draft.picks[key] or {} do
        if v == value then
            return true
        end
    end
    return false
end

-- Picks `value` for field `f`: a multi-select toggles it, anything else replaces its pick.
function reply.pick(draft: Draft, f: model.Field, value: string)
    if f.kind ~= "multi" then
        draft.picks[f.key] = { value }
        return
    end
    local list = draft.picks[f.key] or {}
    for i, v in list do
        if v == value then
            table.remove(list, i)
            draft.picks[f.key] = list
            return
        end
    end
    table.insert(list, value)
    draft.picks[f.key] = list
end

-- The answer to send, or nil while a required field (or the only one) is empty.
function reply.answer(fields: { model.Field }, draft: Draft): { [string]: any }?
    local answer: { [string]: any } = {}
    for _, f in fields do
        local typedRaw = draft.typed[f.key]
        local typed = if typedRaw then trim(typedRaw) else ""
        local picks = draft.picks[f.key] or {}
        local value: any = nil
        if f.kind == "multi" then
            local all = table.clone(picks)
            if typed ~= "" then
                table.insert(all, typed)
            end
            value = if #all > 0 then all else nil
        elseif f.kind == "boolean" then
            value = if picks[1] then picks[1] == "true" else nil
        elseif f.kind == "number" then
            value = if typed ~= "" then tonumber(typed) else nil
        else
            value = if typed ~= "" then typed else picks[1]
        end
        if value ~= nil then
            answer[f.key] = value
        elseif f.required or #fields == 1 then
            return nil
        end
    end
    return answer
end

return reply