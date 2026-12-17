---Reuse the last completion while the user types along with it (ISS-034).
---
---The common case while typing is that the user is writing exactly what the
---model already proposed. Re-requesting on every keystroke pays 26-71ms for an
---answer we are already holding, and makes the suggestion flicker as it is
---replaced by an identical one.
---
---So: remember the completion with the prefix and suffix it was generated for.
---If the new prefix is the old prefix plus characters the cached completion
---itself begins with, the remainder is still the right answer - serve it with
---no request at all.
local M = {}

---@class pair.CompletionCache
---@field bufnr integer
---@field prefix string
---@field suffix string
---@field completion string
---@field mode string "single" or "multi"

---@type pair.CompletionCache|nil
M._entry = nil

---@param bufnr integer
---@param prefix string
---@param suffix string
---@param completion string
---@param mode string "single" or "multi"
function M.store(bufnr, prefix, suffix, completion, mode)
  if type(completion) ~= "string" or completion == "" then
    M._entry = nil
    return
  end
  M._entry = {
    bufnr = bufnr,
    prefix = prefix,
    suffix = suffix,
    completion = completion,
    mode = mode or "single",
  }
end

function M.clear()
  M._entry = nil
end

---What remains of the cached completion for this position, if it still applies.
---@param bufnr integer
---@param prefix string
---@param suffix string
---@param mode string mode of the request being served
---@return string|nil remainder
function M.reuse(bufnr, prefix, suffix, mode)
  local entry = M._entry
  if not entry or entry.bufnr ~= bufnr then
    return nil
  end

  -- A single line cached earlier is not an answer to a request for a block.
  -- Serving it would make an explicit :PairAnalyze silently return less than
  -- it was asked for.
  if entry.mode ~= (mode or "single") then
    return nil
  end

  -- The text after the cursor must be unchanged: a different suffix is a
  -- different question, even if the prefix matches.
  if entry.suffix ~= suffix then
    return nil
  end

  -- Nothing typed since: the whole completion still stands.
  if prefix == entry.prefix then
    return entry.completion
  end

  -- Only an extension of the same prefix can reuse it. Anything else - a
  -- deletion, an edit earlier in the file - is a different context.
  if #prefix <= #entry.prefix or prefix:sub(1, #entry.prefix) ~= entry.prefix then
    return nil
  end

  local typed = prefix:sub(#entry.prefix + 1)

  -- The user must have typed what the model proposed. One divergent character
  -- and the rest of the completion is answering a question that changed.
  if entry.completion:sub(1, #typed) ~= typed then
    return nil
  end

  local remainder = entry.completion:sub(#typed + 1)
  if remainder == "" then
    -- Fully consumed: the proposal has been accepted by hand.
    M._entry = nil
    return nil
  end

  return remainder
end

---Drop anything cached for a buffer that is going away.
---@param bufnr integer
function M.forget(bufnr)
  if M._entry and M._entry.bufnr == bufnr then
    M._entry = nil
  end
end

return M
