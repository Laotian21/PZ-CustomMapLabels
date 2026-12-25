if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end
local real = require
local packs = {}
packs.guide = { packId = "guide", guide = { doc = { items = {} } }, regionsById = {} }
packs.guide.regionsById.r1 = { name = { en = "North", cn = "Bei" }, symbols = { { id = "s1" } } }
local calls = {}
function require(k)
    if k == "CML_PackManager" then
        return {
            getPack = function(id) local p = packs[id]; return p, p and "file" or nil, p and "guide.json" or nil end,
            getPacks = function() return { { packId = "guide", pack = packs.guide, source = "file", sourceId = "guide.json", rawText = "stable" } } end,
            sourceIsCurrent = function(entry) calls.source = entry; return true end,
        }
    end
    if k == "CML_PackEditor" then
        return {
            unlockRegion = function(map, id, reg, opts) calls.begin = { map = map, id = id, reg = reg, opts = opts }; return true end,
            computeEditDiff = function() return { ok = true } end,
            saveAndRelock = function() return true end,
            discardAndRelock = function() return true end,
        }
    end
    if k == "CML_GuideImport" then return { personalRegion = function(entry, rid) calls.copy = { entry = entry, rid = rid }; return "canvas-json" end } end
    return real(k)
end
local Draft = require("CML_PackDraft")
local p = assert(Draft.policy("guide"))
assert(p.readOnly and p.mode == "guide_read_only")
local q = assert(Draft.preview("guide", "r1"))
assert(q.readOnly and q.symbolCount == 1)
local ok = assert(Draft.begin("map", "guide", "r1"))
assert(calls.begin.opts.draftPolicy == "guide_read_only")
local map = {}
assert(not Draft.openPreview(map, "guide", "r1"))
assert(map._cmlPackGuidePreview == nil)
assert(not Draft.closePreview(map))
print("P3.25b guide preview policy PASS")
