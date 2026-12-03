// A question form's answer, as Rune's question dock builds it (`session-view` `dock::question`
// `Dock::answer`): a typed answer wins over a picked one for text, a multi-select sends its picks
// and any typed one, a yes/no sends a boolean and a number field its typed number. A required
// field without an answer (or the only field) means there is nothing to send yet.

function emptyDraft() {
    return { picks: {}, typed: {} };
}

function trim(text) {
    return text.replace(/^\s+/, "").replace(/\s+$/, "");
}

// Whether a field takes typed text: free text, a text field that allows its own answer, a number.
function typable(f) {
    if (f.kind === "number") {
        return true;
    } else if (f.kind === "text") {
        return f.custom || f.options.length === 0;
    } else if (f.kind === "multi") {
        return f.custom;
    }
    return false;
}

// The options a field offers to pick from: a yes/no's two, else its own.
function options(f, I18n) {
    if (f.kind === "boolean") {
        return [
            { value: "true", label: I18n.T("answer.yes") },
            { value: "false", label: I18n.T("answer.no") },
        ];
    }
    return f.options;
}

// Whether a pick sends the form at once: a single field you answer with one pick.
function instant(b) {
    const f = b.fields[0];
    return b.fields.length === 1 && f != null && (f.kind === "boolean" || (f.kind === "text" && f.options.length > 0));
}

function picked(draft, key, value) {
    for (const v of draft.picks[key] ?? []) {
        if (v === value) {
            return true;
        }
    }
    return false;
}

// Picks `value` for field `f`: a multi-select toggles it, anything else replaces its pick.
function pick(draft, f, value) {
    if (f.kind !== "multi") {
        draft.picks[f.key] = [value];
        return;
    }
    const list = draft.picks[f.key] ?? [];
    const i = list.indexOf(value);
    if (i >= 0) {
        list.splice(i, 1);
    } else {
        list.push(value);
    }
    draft.picks[f.key] = list;
}

// The answer to send, or null while a required field (or the only one) is empty.
function answer(fields, draft) {
    const out = {};
    for (const f of fields) {
        const typedRaw = draft.typed[f.key];
        const typed = typedRaw ? trim(typedRaw) : "";
        const picks = draft.picks[f.key] ?? [];
        let value;
        if (f.kind === "multi") {
            const all = picks.slice();
            if (typed !== "") {
                all.push(typed);
            }
            value = all.length > 0 ? all : undefined;
        } else if (f.kind === "boolean") {
            value = picks[0] != null ? picks[0] === "true" : undefined;
        } else if (f.kind === "number") {
            value = typed !== "" ? Number(typed) : undefined;
        } else {
            value = typed !== "" ? typed : picks[0];
        }
        if (value !== undefined) {
            out[f.key] = value;
        } else if (f.required || fields.length === 1) {
            return null;
        }
    }
    return out;
}

module.exports = { emptyDraft, typable, options, instant, picked, pick, answer };
