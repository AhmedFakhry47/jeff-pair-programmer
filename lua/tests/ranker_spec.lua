-- ISS-018: the acceptance ranker's scoring half.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local ranker = require("pair.core.ranker")

local HERE = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local MODEL = HERE .. "/fixtures_ranker.json"
local CASES = HERE .. "/fixtures_ranker_cases.json"
local EXPECTED = HERE .. "/fixtures_ranker_expected.json"

local function read_json(path)
  local fd = assert(io.open(path, "r"), "missing fixture: " .. path)
  local raw = fd:read("*a")
  fd:close()
  return vim.json.decode(raw)
end

---Rebuild a suggestion from a feature record, mirroring the trainer's inputs.
local function suggestion_from(record)
  local indent = record.indent or 0
  local len = record.line_len or 0
  return {
    rule = record.rule,
    provider = record.provider,
    category = record.category,
    severity = record.severity,
    confidence = record.confidence,
    lnum = (record.lnum_bucket or 0) * 50,
    index = record.position_in_list,
    text = string.rep(" ", indent) .. string.rep("x", math.max(0, len - indent)),
    fix = record.has_fix and {} or nil,
  }
end

local function extra_from(record)
  return { lang = record.lang, buffer_lines = (record.buffer_lines_bucket or 0) * 100 }
end

describe("ranker", function()
  describe("loading", function()
    it("returns nil when no model file exists", function()
      ranker.unload()
      expect.falsy(ranker.load("/tmp/definitely-not-a-ranker-" .. os.time() .. ".json"))
      expect.falsy(ranker.is_loaded())
    end)

    it("tolerates a corrupt model file", function()
      local path = vim.fn.tempname()
      local fd = io.open(path, "w")
      fd:write("{not json at all")
      fd:close()

      expect.no_error(function()
        ranker.load(path)
      end)
      expect.falsy(ranker.is_loaded(), "a corrupt model must not be used")

      vim.fn.delete(path)
    end)

    it("rejects JSON without weights", function()
      local path = vim.fn.tempname()
      local fd = io.open(path, "w")
      fd:write('{"version":1}')
      fd:close()

      ranker.load(path)
      expect.falsy(ranker.is_loaded())

      vim.fn.delete(path)
    end)

    it("loads the committed fixture", function()
      expect.truthy(ranker.load(MODEL))
      expect.truthy(ranker.is_loaded())
      expect.equal(type(ranker.model().weights), "table")
    end)
  end)

  describe("parity with the Python trainer", function()
    it("agrees to within 1e-9 on every fixture case", function()
      ranker.load(MODEL)
      local cases = read_json(CASES)
      local expected = read_json(EXPECTED)

      expect.equal(#cases, #expected, "fixture arity")

      local worst = 0
      for i, record in ipairs(cases) do
        local got = ranker.score(suggestion_from(record), extra_from(record))
        local delta = math.abs(got - expected[i])
        worst = math.max(worst, delta)
      end

      expect.truthy(
        worst < 1e-9,
        string.format("max divergence %.3e must be < 1e-9 (Lua and Python must agree)", worst)
      )
    end)

    it("produces probabilities in [0,1]", function()
      ranker.load(MODEL)
      for _, record in ipairs(read_json(CASES)) do
        local score = ranker.score(suggestion_from(record), extra_from(record))
        expect.truthy(score >= 0 and score <= 1, "score out of range: " .. tostring(score))
      end
    end)
  end)

  describe("featurisation", function()
    it("emits one-hot and cross terms", function()
      ranker.load(MODEL)
      local features = ranker.featurise(
        { rule = "R004", provider = "rules", category = "best_practices", severity = "warning", text = "  x" },
        { lang = "python" }
      )

      expect.equal(features["rule=R004"], 1.0)
      expect.equal(features["lang=python"], 1.0)
      expect.equal(features["rule=R004&lang=python"], 1.0, "the interaction term must be present")
      expect.equal(features["indent"], 2 * 0.25)
    end)

    it("omits absent fields rather than emitting zeros", function()
      ranker.load(MODEL)
      local features = ranker.featurise({ rule = "R001", text = "" }, {})
      expect.falsy(features["lang="])
      expect.falsy(features["buffer_lines_bucket"])
    end)
  end)

  describe("apply", function()
    it("replaces confidence and records the prior", function()
      ranker.load(MODEL)
      local suggestions = {
        {
          rule = "R004",
          provider = "rules",
          category = "best_practices",
          severity = "warning",
          confidence = 0.7,
          lnum = 10,
          text = "if (a == b) {}",
        },
      }

      ranker.apply(suggestions, { lang = "javascript", buffer_lines = 100 })

      expect.equal(suggestions[1].prior_confidence, 0.7)
      expect.equal(suggestions[1].scored_by, "ranker")
      expect.truthy(suggestions[1].confidence ~= 0.7, "confidence should now be learned")
    end)

    it("is a no-op with no model loaded", function()
      ranker.unload()
      local suggestions = { { rule = "R004", confidence = 0.7, text = "x" } }
      ranker.apply(suggestions, {})

      expect.equal(suggestions[1].confidence, 0.7, "hand-written confidence is preserved")
      expect.falsy(suggestions[1].scored_by)
    end)

    it("scores nil without a model", function()
      ranker.unload()
      expect.falsy(ranker.score({ rule = "R001", text = "x" }, {}))
    end)
  end)

  describe("integration", function()
    it("changes which suggestions survive the confidence filter", function()
      ranker.load(MODEL)
      local generator = require("pair.core.recommendation_generator")

      -- A high floor: only suggestions the ranker likes should survive.
      config.setup({
        filetypes = { "javascript" },
        suggestions = { minimum_confidence = 0.99, max_count = 10 },
      })

      local bufnr = t.make_buffer({ "console.log(1);", "if (a == b) {}" }, "javascript")
      local context = require("pair.core.context_builder").capture(bufnr)

      local suggestions = generator.generate(context)
      ranker.apply(suggestions, { lang = "javascript" })

      -- With a 0.99 floor and learned scores well below it, nothing passes a
      -- re-filter: the ranker is actually influencing the outcome.
      local survived = generator.filter_by_confidence(suggestions, 0.99)
      expect.equal(#survived, 0, "learned confidences are not all ~1.0")

      vim.api.nvim_buf_delete(bufnr, { force = true })
      config.reset()
      ranker.unload()
    end)
  end)
end)
