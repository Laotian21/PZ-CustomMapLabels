-- CustomMapLabels_Packs P3a -- Interactive Area Selection Geometry & Label Pack Exporter
-- Pure Lua logic (zero UI coupling):
--   * Ordered add/sub selection geometry (world-space rectangles & non-self-intersecting polygons with AABB fast-reject)
--   * Safe read-only Java symbol adapter (never mutates player symbols, never calls sym:createCopy())
--   * Strict ownership/privacy filtering (excludes CML managed/leaked symbols, vanilla annotations, and foreign shared notes)
--   * B42 91-icon vanilla baseline detection + non-vanilla texture-path/catalog attribution
--   * Deterministic sorting before 2000-symbol truncation + Schema v1 DTO encoding & round-trip verification
-- Pure ASCII source code.

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local ModIndex = require("CML_ModIndex")
local Registry = require("CML_Registry")
local MapNames = require("CML_MapNames")
local Engine = require("CML_Engine")
local MapText = require("CML_MapText")
local SymbolTracker = require("CML_SymbolTracker")
local Conflicts = require("CML_PackConflicts")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Exporter = {}

Exporter.MAX_OPS = 64
Exporter.MAX_POLY_VERTICES = 64
Exporter.BOUNDARY_EPS = 1e-6
Exporter.MIN_POLY_AREA = 1e-3
Exporter.MOD_SCOPE_RADIUS = 1200
Exporter.VANILLA_TOWN_RADIUS = 1800
Exporter.RECOMMENDED_MIN_ZOOM = 11.0
Exporter.DENSE_SYMBOL_THRESHOLD = 200
Exporter.MERGE_EPSILON = 1.25
Exporter.AUTO_GROUP_RADIUS = 1800

-- Canonical Build 42 vanilla MapSymbolDefinitions baseline (91 unique symbolIds from shared/Definitions/MapSymbolDefinitions.lua).
Exporter.VANILLA_BASELINE_VERSION = "B42"
Exporter.VANILLA_SYMBOL_IDS = {
    ArrowEast = true, ArrowNorth = true, ArrowSouth = true, ArrowWest = true,
    ArrowNorthWest = true, ArrowNorthEast = true, ArrowSouthWest = true, ArrowSouthEast = true,
    Apple = true, Asterisk = true, Axe = true, Boat = true, Burger = true,
    Checkmark = true, Club = true, Diamond = true, Heart = true, Spade = true,
    Cross = true, DollarSign = true, Exclamation = true,
    FaceDead = true, FaceHappy = true, FaceSad = true, Fire = true, Fish = true,
    Garbage = true, Gears = true, Gun = true, House = true, KnifeFork = true,
    Leaf = true, Lightning = true, Lock = true, MedCross = true, Moon = true,
    Circle = true, Pill = true, Question = true, Radiation = true, Skull = true,
    Star = true, Sun = true, Target = true, Tent = true, Trap = true,
    Waves = true, Wrench = true, X = true, Z = true, VHS = true,
    Triangle = true, Tree = true, Tire = true, SteeringWheel = true, Snowflake = true,
    Skyscraper = true, Shirt = true, Sheep = true, Rabbit = true, Cow = true,
    Deer = true, Pig = true, Chicken = true, Rodent = true, Raccoon = true,
    Turkey = true, Bird = true, Police = true, Pawprint = true, Lightbulb = true,
    Ladder = true, Knife = true, Key = true, Heartbroken = true, Hammer = true,
    Furnace = true, Fuel = true, Flower = true, Eye = true, Egg = true,
    Door = true, CrossedSwords = true, Columns = true, Bullets = true, Book = true,
    Bomb = true, Bed = true, Baseball = true, Armor = true, Anvil = true,
}

-- Canonical B42 Kentucky vanilla towns for automatic region suggestion when not inside an active mod map.
-- Chinese names use UTF-8 escape sequences? No: pure ASCII source rule! Keep English defaults here and look up
-- MapLabel_<Town> via getTextOrNull() at runtime so Chinese players automatically get localized town names!
Exporter.VANILLA_TOWNS = {
    { id = "muldraugh", labelKey = "MapLabel_Muldraugh", en = "Muldraugh", x = 10680, y = 9850 },
    { id = "rosewood", labelKey = "MapLabel_Rosewood", en = "Rosewood", x = 8150, y = 11550 },
    { id = "riverside", labelKey = "MapLabel_Riverside", en = "Riverside", x = 6350, y = 5320 },
    { id = "west_point", labelKey = "MapLabel_WestPoint", en = "West Point", x = 11900, y = 6900 },
    { id = "louisville", labelKey = "MapLabel_Louisville", en = "Louisville", x = 12750, y = 2150 },
    { id = "march_ridge", labelKey = "MapLabel_MarchRidge", en = "March Ridge", x = 10050, y = 12750 },
    { id = "fallas_lake", labelKey = "MapLabel_FallasLake", en = "Fallas Lake", x = 7250, y = 8350 },
    { id = "echo_creek", labelKey = "MapLabel_EchoCreek", en = "Echo Creek", x = 3550, y = 10950 },
    { id = "brandenburg", labelKey = "MapLabel_Brandenburg", en = "Brandenburg", x = 2100, y = 6200 },
    { id = "irvington", labelKey = "MapLabel_Irvington", en = "Irvington", x = 2500, y = 14100 },
    { id = "valley_station", labelKey = "MapLabel_ValleyStation", en = "Valley Station", x = 13650, y = 5500 },
    { id = "dixie", labelKey = "MapLabel_Dixie", en = "Dixie", x = 11500, y = 8800 },
}

local function buildAmmSExactIds()
    local set = {}
    local groups = {
        { "AmmSCar_", 15 },
        { "AmmSFurniture_", 25 },
        { "AmmSSign_", 14 },
        { "AmmSTool_", 28 },
        { "AmmSWeapon_", 13 },
    }
    for _, g in ipairs(groups) do
        for i = 1, g[2] do
            set[g[1] .. tostring(i)] = true
        end
    end
    return set
end

-- Verified icon mod signatures (ONLY Workshop IDs & exact symbol sets verified against real Steam Workshop mods;
-- NEVER guesses via loose substrings!).
Exporter.KNOWN_ICON_MODS = {
    {
        modId = "ExtraMapSymbols",
        workshopId = "2701170568",
        name = "Extra Map Symbols",
        pathSegments = { "extramapsymbols" },
    },
    {
        modId = "AMMS_Standalone",
        workshopId = "3020323164",
        name = "Add More Map Symbols (AMMS)",
        pathSegments = { "addmoremapsymbols", "amms_standalone" },
        exactSymbolIds = buildAmmSExactIds(),
    },
    {
        modId = "MapSymbolsPlusDeonHand",
        workshopId = "3399645148",
        name = "Map Symbols Plus (Hand-drawn)",
        pathSegments = { "mapsymbolsplus", "mapsymbolsplusdeonhand" },
        exactSymbolIds = {
            MAmmo1 = true, MAmmo2 = true, MAmmo3 = true, MAssault = true, MBBQ = true,
            MBasement = true, MBottle = true, MBunker = true, MBus = true, MChicken = true,
            MCircle = true, MCow = true, MCrossover = true, MFoodFresh = true, MFoodPreserved = true,
            MForge = true, MForkSpoon = true, MFurnace = true, MGasStation = true, MGashelmet = true,
            MGasmask = true, MGenerator = true, MHelmet = true, MMetalBandsaw = true, MMilitary = true,
            MMotorcycle = true, MParking = true, MPassenger = true, MPickup = true, MPig = true,
            MPistol = true, MPropane = true, MRV = true, MRabbit = true, MSafePin = true,
            MSafehouse = true, MSheep = true, MShotgun = true, MSkull = true, MSniper = true,
            MStove = true, MTrailer = true, MTruck = true, MTurkey = true, MUknownPin = true,
            MVan = true, MWarningPin = true, MWater = true, MWaterpump = true, MWell = true,
            MWreck = true,
        },
    },
}

local HUGE = math.huge or (1 / 0)

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= HUGE and n ~= -HUGE
end

local function roundNumber(n, decimals)
    if not isFinite(n) then
        return 0
    end
    local factor = 10 ^ (decimals or 0)
    if n >= 0 then
        return math.floor(n * factor + 0.5) / factor
    end
    return math.ceil(n * factor - 0.5) / factor
end

local function sanitizeAsciiId(raw, fallback)
    local s = type(raw) == "string" and raw or ""
    s = s:gsub("[^A-Za-z0-9_%.%-]", "_")
    s = s:gsub("%.%.+", "_")
    s = s:gsub("^[_%.%-]+", ""):gsub("[_%.%-]+$", "")
    if #s > Schema.LIMITS.MAX_ID_LENGTH then
        s = s:sub(1, Schema.LIMITS.MAX_ID_LENGTH)
    end
    if s == "" then
        return fallback or "custom_pack"
    end
    return s
end

Exporter.sanitizeAsciiId = sanitizeAsciiId

-- =========================================================================
-- 1. Selection Geometry Engine (Rectangles & Non-Self-Intersecting Polygons)
-- =========================================================================

local function pointOnSegment(px, py, ax, ay, bx, by, eps)
    eps = eps or Exporter.BOUNDARY_EPS
    local minX = ax < bx and ax or bx
    local maxX = ax > bx and ax or bx
    local minY = ay < by and ay or by
    local maxY = ay > by and ay or by
    if px < minX - eps or px > maxX + eps or py < minY - eps or py > maxY + eps then
        return false
    end
    local dx = bx - ax
    local dy = by - ay
    local lenSq = dx * dx + dy * dy
    if lenSq <= eps * eps then
        local ddx = px - ax
        local ddy = py - ay
        return (ddx * ddx + ddy * ddy) <= eps * eps
    end
    local cross = math.abs((px - ax) * dy - (py - ay) * dx)
    return (cross * cross) <= (eps * eps * lenSq)
end

local function orient2d(ax, ay, bx, by, cx, cy)
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
end

local function segmentsIntersect(ax, ay, bx, by, cx, cy, dx, dy)
    local eps = Exporter.BOUNDARY_EPS
    local o1 = orient2d(ax, ay, bx, by, cx, cy)
    local o2 = orient2d(ax, ay, bx, by, dx, dy)
    local o3 = orient2d(cx, cy, dx, dy, ax, ay)
    local o4 = orient2d(cx, cy, dx, dy, bx, by)

    if ((o1 > eps and o2 < -eps) or (o1 < -eps and o2 > eps))
        and ((o3 > eps and o4 < -eps) or (o3 < -eps and o4 > eps))
    then
        return true
    end
    if math.abs(o1) <= eps and pointOnSegment(cx, cy, ax, ay, bx, by, eps) then return true end
    if math.abs(o2) <= eps and pointOnSegment(dx, dy, ax, ay, bx, by, eps) then return true end
    if math.abs(o3) <= eps and pointOnSegment(ax, ay, cx, cy, dx, dy, eps) then return true end
    if math.abs(o4) <= eps and pointOnSegment(bx, by, cx, cy, dx, dy, eps) then return true end
    return false
end

function Exporter.validatePolygon(rawPoints)
    if type(rawPoints) ~= "table" then
        return nil, "polygon points must be a table"
    end

    -- Deduplicate consecutive identical points and trailing closing duplicate
    local pts = {}
    local epsSq = Exporter.BOUNDARY_EPS * Exporter.BOUNDARY_EPS
    for i = 1, #rawPoints do
        local p = rawPoints[i]
        if type(p) ~= "table" or not isFinite(p.x) or not isFinite(p.y) then
            return nil, "polygon vertex #" .. tostring(i) .. " has invalid coordinates"
        end
        local prev = pts[#pts]
        if not prev then
            pts[#pts + 1] = { x = p.x, y = p.y }
        else
            local dx = p.x - prev.x
            local dy = p.y - prev.y
            if (dx * dx + dy * dy) > epsSq then
                pts[#pts + 1] = { x = p.x, y = p.y }
            end
        end
    end

    while #pts >= 2 do
        local first = pts[1]
        local last = pts[#pts]
        local dx = last.x - first.x
        local dy = last.y - first.y
        if (dx * dx + dy * dy) <= epsSq then
            pts[#pts] = nil
        else
            break
        end
    end

    if #pts < 3 then
        return nil, "polygon must have at least 3 distinct vertices"
    end
    if #pts > Exporter.MAX_POLY_VERTICES then
        return nil, "polygon exceeds max vertex limit (" .. tostring(Exporter.MAX_POLY_VERTICES) .. ")"
    end

    -- Reject self-intersecting non-adjacent edges FIRST (a symmetric bowtie has signed area 0!)
    local n = #pts
    for i = 1, n do
        local a1 = pts[i]
        local a2 = pts[(i % n) + 1]
        for j = i + 2, n do
            if not (i == 1 and j == n) then
                local b1 = pts[j]
                local b2 = pts[(j % n) + 1]
                if segmentsIntersect(a1.x, a1.y, a2.x, a2.y, b1.x, b1.y, b2.x, b2.y) then
                    return nil, "self-intersecting polygon is not supported"
                end
            end
        end
    end

    -- Non-zero signed area check (rejects collinear/degenerate polygons)
    local area2 = 0
    local minX, maxX = pts[1].x, pts[1].x
    local minY, maxY = pts[1].y, pts[1].y
    for i = 1, n do
        local a = pts[i]
        local b = pts[(i % n) + 1]
        area2 = area2 + (a.x * b.y - b.x * a.y)
        if a.x < minX then minX = a.x end
        if a.x > maxX then maxX = a.x end
        if a.y < minY then minY = a.y end
        if a.y > maxY then maxY = a.y end
    end
    local area = math.abs(area2) * 0.5
    if area < Exporter.MIN_POLY_AREA then
        return nil, "polygon area is too small or collinear"
    end

    return pts, nil, { minX = minX, minY = minY, maxX = maxX, maxY = maxY }, area
end

function Exporter.makeRectOp(mode, x1, y1, x2, y2)
    if mode ~= "add" and mode ~= "sub" then
        return nil, "op mode must be 'add' or 'sub'"
    end
    if not isFinite(x1) or not isFinite(y1) or not isFinite(x2) or not isFinite(y2) then
        return nil, "rect coordinates must be finite numbers"
    end
    local minX = x1 < x2 and x1 or x2
    local maxX = x1 > x2 and x1 or x2
    local minY = y1 < y2 and y1 or y2
    local maxY = y1 > y2 and y1 or y2
    return {
        mode = mode,
        kind = "rect",
        rect = { x1 = minX, y1 = minY, x2 = maxX, y2 = maxY },
        aabb = { minX = minX, minY = minY, maxX = maxX, maxY = maxY },
    }, nil
end

function Exporter.makePolyOp(mode, rawPoints)
    if mode ~= "add" and mode ~= "sub" then
        return nil, "op mode must be 'add' or 'sub'"
    end
    local pts, err, aabb = Exporter.validatePolygon(rawPoints)
    if not pts then
        return nil, err
    end
    return {
        mode = mode,
        kind = "poly",
        points = pts,
        aabb = aabb,
    }, nil
end

function Exporter.pointInRect(wx, wy, rect)
    local eps = Exporter.BOUNDARY_EPS
    return wx >= (rect.x1 - eps) and wx <= (rect.x2 + eps)
        and wy >= (rect.y1 - eps) and wy <= (rect.y2 + eps)
end

function Exporter.pointInPolygon(wx, wy, pts)
    local n = #pts
    if n < 3 then
        return false
    end
    local eps = Exporter.BOUNDARY_EPS
    -- Boundary check first (inclusive boundary)
    for i = 1, n do
        local a = pts[i]
        local b = pts[(i % n) + 1]
        if pointOnSegment(wx, wy, a.x, a.y, b.x, b.y, eps) then
            return true
        end
    end
    -- Standard even-odd ray-casting to +X
    local inside = false
    local j = n
    for i = 1, n do
        local xi, yi = pts[i].x, pts[i].y
        local xj, yj = pts[j].x, pts[j].y
        local crossesY = ((yi > wy) ~= (yj > wy))
        if crossesY then
            local intersectX = xi + (wy - yi) * (xj - xi) / (yj - yi)
            if wx < intersectX then
                inside = not inside
            end
        end
        j = i
    end
    return inside
end

function Exporter.opContainsPoint(op, wx, wy)
    if not op then
        return false
    end
    local bb = op.aabb
    if bb then
        local eps = Exporter.BOUNDARY_EPS
        if wx < bb.minX - eps or wx > bb.maxX + eps or wy < bb.minY - eps or wy > bb.maxY + eps then
            return false
        end
    end
    if op.kind == "rect" then
        return Exporter.pointInRect(wx, wy, op.rect)
    elseif op.kind == "poly" then
        return Exporter.pointInPolygon(wx, wy, op.points)
    end
    return false
end

-- Ordered boolean evaluation: later ops override earlier ops (boundary subtract wins when sub follows add).
function Exporter.containsPoint(ops, wx, wy)
    if type(ops) ~= "table" or #ops == 0 then
        return false
    end
    if not isFinite(wx) or not isFinite(wy) then
        return false
    end
    local inside = false
    for i = 1, #ops do
        local op = ops[i]
        if Exporter.opContainsPoint(op, wx, wy) then
            if op.mode == "add" then
                inside = true
            elseif op.mode == "sub" then
                inside = false
            end
        end
    end
    return inside
end

-- =========================================================================
-- 2. Read-Only Java Symbol Extraction & Privacy/Ownership Filtering
-- =========================================================================

local function readProperty(obj, methodName)
    local fn = obj[methodName]
    if type(fn) ~= "function" then
        return false
    end
    return true, fn(obj)
end

local function safeCall(obj, methodName)
    if obj == nil then return false, nil end
    local ok, found, res = pcall(readProperty, obj, methodName)
    if not ok or not found then
        return false, nil
    end
    return true, res
end

local function recordSkip(reasons, key)
    reasons[key] = (reasons[key] or 0) + 1
end

function Exporter.clientMode()
    if type(isClient) ~= "function" then return nil end
    local ok, client = pcall(isClient)
    if ok and type(client) == "boolean" then return client end
end

-- B42 reports false for isAuthorLocalPlayer on private notes, and throws
-- outside multiplayer. Only shared notes have a network author.
function Exporter.nativePermission(sym, includeShared)
    local okShared, shared = safeCall(sym, "isShared")
    if not okShared then return false, "shared_getter_error", true end
    if type(shared) ~= "boolean" then return false, "shared_unknown", true end
    if shared and includeShared ~= true then return false, "shared_excluded", false end
    local client = Exporter.clientMode()
    if client == nil then return false, "client_mode_unknown", true end
    if client then
        if shared then
            local okAuthor, own = safeCall(sym, "isAuthorLocalPlayer")
            if not okAuthor or type(own) ~= "boolean" then return false, "author_getter_error", true end
            if not own then return false, "foreign_shared_excluded", false end
        end
        local okCan, can = safeCall(sym, "canClientModify")
        if not okCan or type(can) ~= "boolean" then return false, "can_modify_getter_error", true end
        if not can then return false, shared and "foreign_shared_excluded" or "private_locked", false end
    end
    return true, nil, false
end

-- Reads a single WorldMapBaseSymbolV2 into a pure-Lua snapshot table (NEVER mutates or calls createCopy()).
-- Returns (snapshot, skipReason, isReadError) so read errors are strictly separated from business filters (P3.2 B1).
local function readCustomColor(sym)
    if sym.hasCustomColor~=nil then return sym:hasCustomColor() end
end

function Exporter.extractSymbolSnapshot(symAPI, sym, index, opts)
    opts = opts or {}
    if symAPI == nil or sym == nil then
        return nil, "nil_symbol", true
    end

    -- Most marks on large maps belong to a rendered pack. A verified
    -- non-player flag is sufficient to exclude them; no style reads needed.
    local okUser, isUser = safeCall(sym, "isUserDefined")
    if okUser and isUser==false and Engine.hasSymbolRecord(symAPI,sym) then
        return nil,"cml_managed",false
    end

    -- B1/I1: Exclude CML-owned symbols and verified pending leaked restores
    local excluded, excludeReason = Engine.isExportExcluded(symAPI, sym)
    if excluded then
        return nil, excludeReason or "cml_managed", (excludeReason == "identity_read_error")
    end
    if not opts.keepRawColor and MapText and type(MapText.isCurrentSuppressedDuplicate) == "function"
        and MapText.isCurrentSuppressedDuplicate(sym) then
        return nil, "suppressed_duplicate", false
    end

    if not okUser or type(isUser) ~= "boolean" then
        return nil, "user_getter_error", true
    end
    if isUser ~= true then
        return nil, "non_user_defined", false
    end

    local sharedOk, sharedReason, sharedReadErr = Exporter.nativePermission(sym, opts.includeShared == true)
    if not sharedOk then
        return nil, sharedReason, sharedReadErr == true
    end

    local okText, isText = safeCall(sym, "isText")
    local okTex, isTex = safeCall(sym, "isTexture")
    if not okText or not okTex or type(isText) ~= "boolean" or type(isTex) ~= "boolean" then
        return nil, "kind_getter_error", true
    end

    local kind = nil
    if isText == true then
        kind = "text"
    elseif isTex == true then
        kind = "texture"
    else
        return nil, "unsupported_kind", false
    end

    local okX, wx = safeCall(sym, "getWorldX")
    local okY, wy = safeCall(sym, "getWorldY")
    if not okX or not okY or not isFinite(wx) or not isFinite(wy) then
        return nil, "coord_error", true
    end

    -- These B42 getters are part of the serialized identity.
    local okStyle,sc,rot,ax,ay,minZ,maxZ,r,g,b,a,mp,az=SymbolTracker.readStyle(sym)
    if not (okStyle and isFinite(r) and isFinite(g) and isFinite(b) and isFinite(a)
        and isFinite(sc) and isFinite(rot) and isFinite(ax) and isFinite(ay)
        and isFinite(minZ) and isFinite(maxZ)) then
        return nil,"style_getter_error",true
    end
    -- Editing compares save bytes, so do not round before the 1/255 conversion.
    if not opts.keepRawColor then
        r,g,b,a=roundNumber(r,4),roundNumber(g,4),roundNumber(b,4),roundNumber(a,4)
    end
    local hasColor=not (r==0 and g==0 and b==0 and a==0)
    local okCC,cc=pcall(readCustomColor,sym)
    if not okCC or (cc~=nil and type(cc)~="boolean") then return nil,"style_getter_error",true end
    if cc==false then hasColor=false end

    local scaleVal=sc>0 and math.min(50,roundNumber(sc,4)) or 1.0
    local rotVal=roundNumber(rot,3)
    local axVal,ayVal=roundNumber(ax,4),roundNumber(ay,4)
    local minZVal=minZ>=0 and roundNumber(minZ,2) or 0.0
    local maxZVal=maxZ>=0 and roundNumber(maxZ,2) or 24.0
    if maxZVal > 24.0 then maxZVal = 24.0 end
    if minZVal > maxZVal then minZVal = maxZVal end

    local snap = {
        index = index,
        kind = kind,
        x = roundNumber(wx, 2),
        y = roundNumber(wy, 2),
        r = r,
        g = g,
        b = b,
        a = a,
        hasColor = hasColor,
        scale = scaleVal,
        rotation = rotVal,
        anchorX = axVal,
        anchorY = ayVal,
        matchPerspective = mp,
        applyZoom = az,
        minZoom = minZVal,
        maxZoom = maxZVal,
    }

    if kind == "text" then
        local okTran, tran = safeCall(sym, "getTranslatedText")
        local okUntran, untran = safeCall(sym, "getUntranslatedText")
        if not okTran or not okUntran then
            return nil, "text_getter_error", true
        end
        local textVal = nil
        if type(tran) == "string" and tran ~= "" then
            textVal = tran
        elseif type(untran) == "string" and untran ~= "" then
            textVal = untran
        end
        if not textVal or not SymbolTracker.isTrackableText(textVal) then
            return nil, "untrackable_text", false
        end
        if #textVal > Schema.LIMITS.MAX_TEXT_LENGTH then
            return nil, "text_too_long", false
        end
        local okLayer, layerID = safeCall(sym, "getLayerID")
        if not okLayer or type(layerID)~="string" then return nil,"layer_getter_error",true end
        snap.text = textVal
        snap.layerID = layerID~="" and layerID or "text-note"
    else
        local okSid, symId = safeCall(sym, "getSymbolID")
        if not okSid then
            return nil, "symbol_id_getter_error", true
        end
        if type(symId) ~= "string" or symId == "" then
            return nil, "missing_symbol_id", false
        end
        if #symId > Schema.LIMITS.MAX_NAME_LENGTH then
            return nil, "symbol_id_too_long", false
        end
        snap.symbolId = symId
    end

    if not opts.skipFingerprint and not opts.keepRawColor then
        local fp,okFp=SymbolTracker.buildFingerprint(sym)
        snap.fp=okFp and fp or nil
    end
    return snap, nil, false
end

local function compareSnapshots(a, b)
    local ay = math.floor(a.y + 0.5)
    local by = math.floor(b.y + 0.5)
    if ay ~= by then return ay < by end
    local ax = math.floor(a.x + 0.5)
    local bx = math.floor(b.x + 0.5)
    if ax ~= bx then return ax < bx end
    if a.y ~= b.y then return a.y < b.y end
    if a.x ~= b.x then return a.x < b.x end
    if a.kind ~= b.kind then return a.kind < b.kind end
    local ak = a.kind == "text" and (a.text or "") or (a.symbolId or "")
    local bk = b.kind == "text" and (b.text or "") or (b.symbolId or "")
    if ak ~= bk then return ak < bk end
    local al = a.layerID or ""
    local bl = b.layerID or ""
    if al ~= bl then return al < bl end
    if a.scale ~= b.scale then return a.scale < b.scale end
    if a.rotation ~= b.rotation then return a.rotation < b.rotation end
    if a.anchorX ~= b.anchorX then return a.anchorX < b.anchorX end
    if a.anchorY ~= b.anchorY then return a.anchorY < b.anchorY end
    if a.minZoom ~= b.minZoom then return a.minZoom < b.minZoom end
    if a.maxZoom ~= b.maxZoom then return a.maxZoom < b.maxZoom end
    if (a.matchPerspective == true) ~= (b.matchPerspective == true) then return not a.matchPerspective end
    if (a.applyZoom ~= false) ~= (b.applyZoom ~= false) then return not a.applyZoom end
    if (a.hasColor ~= false) ~= (b.hasColor ~= false) then return not a.hasColor end
    if a.r ~= b.r then return a.r < b.r end
    if a.g ~= b.g then return a.g < b.g end
    if a.b ~= b.b then return a.b < b.b end
    if a.a ~= b.a then return a.a < b.a end
    return (a.index or 0) < (b.index or 0)
end

-- Kahlua's comparator sort is very expensive on large, nearly ordered
-- selections. Merge adjacent runs in Lua and skip already ordered pairs.
local function sortSnapshots(items)
    local n=#items
    if n<48 then table.sort(items,compareSnapshots);return end
    local tmp={}
    local step=1
    while step<n do
        for lo=1,n-step,step*2 do
            local mid=lo+step
            if compareSnapshots(items[mid],items[mid-1]) then
                local hi=math.min(mid+step-1,n)
                local a,b=lo,mid
                for k=lo,hi do
                    if a>=mid or (b<=hi and compareSnapshots(items[b],items[a])) then
                        tmp[k]=items[b]
                        b=b+1
                    else
                        tmp[k]=items[a]
                        a=a+1
                    end
                end
                for k=lo,hi do items[k]=tmp[k] end
            end
        end
        step=step*2
    end
end

function Exporter.computeSelectionCenter(ops, items)
    local minX, maxX, minY, maxY = nil, nil, nil, nil
    local function includePoint(x, y)
        if not isFinite(x) or not isFinite(y) then return end
        if not minX or x < minX then minX = x end
        if not maxX or x > maxX then maxX = x end
        if not minY or y < minY then minY = y end
        if not maxY or y > maxY then maxY = y end
    end

    if type(items) == "table" and #items > 0 then
        for i = 1, #items do
            includePoint(items[i].x, items[i].y)
        end
    elseif type(ops) == "table" then
        for i = 1, #ops do
            local op = ops[i]
            if op.mode == "add" then
                if op.kind == "rect" and op.rect then
                    includePoint(op.rect.x1, op.rect.y1)
                    includePoint(op.rect.x2, op.rect.y2)
                elseif op.kind == "poly" and op.points then
                    for j = 1, #op.points do
                        includePoint(op.points[j].x, op.points[j].y)
                    end
                end
            end
        end
    end

    if not minX then
        return { x = 10680, y = 9850 }
    end
    return {
        x = math.floor((minX + maxX) * 0.5 + 0.5),
        y = math.floor((minY + maxY) * 0.5 + 0.5),
    }
end

-- Scans symAPI within `ops`, returning pure-Lua snapshots (NEVER stores Java references!).
-- Tracks `complete` & `readErrorCount` separately from normal business filters so partial/errored scans
-- can NEVER silently overwrite an existing pack (P3.1 B2).
-- Shared hit testing. The render preview never becomes an export snapshot.
local function getSymbol(api,i) return api:getSymbolByIndex(i) end
local function hit(api,i,ops,opts)
    local ok,sym=pcall(getSymbol,api,i)
    if not ok or not sym then return nil,"enum_error",true end
    if opts.fullMap~=true then
        local okX,x=safeCall(sym,"getWorldX")
        local okY,y=safeCall(sym,"getWorldY")
        if not okX or not okY or not isFinite(x) or not isFinite(y) then return nil,"coord_error",true end
        if not Exporter.containsPoint(ops,x,y) then return end
    end
    return Exporter.extractSymbolSnapshot(api,sym,i,opts)
end

-- Keep at most 160 evenly spaced position samples. No Java wrapper or
-- editable DTO is retained for dense previews. The modal always rescans.
Exporter.OUTLINE_LIMIT=32
function Exporter.previewStep(api,ops,total,job,clock)
    job=job or {pending=true,cursor=0,total=total,matchedTotal=0,items={},textCount=0,
        textureCount=0,customIcons={},icons={},stride=1,readErrorCount=0}
    local start=clock()
    local opts={}
    for i=job.cursor,math.min(total,job.cursor+96)-1 do
        opts.skipFingerprint=job.matchedTotal>=Exporter.OUTLINE_LIMIT
        local item,_,err=hit(api,i,ops,opts)
        if err then job.readErrorCount=job.readErrorCount+1 end
        if item then
            local n=job.matchedTotal
            job.matchedTotal=n+1
            if item.kind=="text" then job.textCount=job.textCount+1
            else
                job.textureCount=job.textureCount+1
                local id=item.symbolId
                if not Exporter.VANILLA_SYMBOL_IDS[id] and not job.icons[id] then
                    job.icons[id]=true
                    job.customIcons[#job.customIcons+1]=id
                end
            end
            if #job.items==160 then
                local keep={}
                for j=1,#job.items,2 do keep[#keep+1]=job.items[j] end
                job.items=keep
                job.stride=job.stride*2
            end
            if n%job.stride==0 then
                job.items[#job.items+1]={x=item.x,y=item.y,index=item.index,fp=item.fp}
            end
        end
        job.cursor=i+1
        if job.cursor%8==0 and clock()-start>=3 then break end
    end
    job.pending=job.cursor<total
    job.dense=job.matchedTotal>Exporter.OUTLINE_LIMIT
    return job
end

function Exporter.scanSymbols(symAPI, ops, opts)
    opts = opts or {}
    local result = {
        clientMode = Exporter.clientMode(),
        ok = true,
        complete = true,
        err = nil,
        items = {},
        textCount = 0,
        textureCount = 0,
        matchedTotal = 0,
        exportedCount = 0,
        truncated = false,
        readErrorCount = 0,
        skippedCount = 0,
        skippedByReason = {},
        customIcons = {},
        center = Exporter.computeSelectionCenter(ops, nil),
    }

    if not symAPI then
        result.ok = false
        result.complete = false
        result.err = "symbols API unavailable"
        return result
    end
    local fullMap = (opts.fullMap == true)
    if not fullMap and (type(ops) ~= "table" or #ops == 0) then
        return result
    end

    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or not isFinite(total) or total < 0 or total%1~=0 then
        result.ok = false
        result.complete = false
        result.err = "failed to read symbol count"
        return result
    end

    local matched = {}
    for i=0,total-1 do
        local snap,why,readError=hit(symAPI,i,ops,opts)
        if snap then
            matched[#matched+1]=snap
        elseif why then
            result.skippedCount=result.skippedCount+1
            recordSkip(result.skippedByReason,why)
            if readError then
                result.readErrorCount=result.readErrorCount+1
                result.complete=false
            end
        end
    end

    local okAfter,after=safeCall(symAPI,"getSymbolCount")
    if not okAfter or after~=total then
        result.complete=false
        result.readErrorCount=result.readErrorCount+1
        recordSkip(result.skippedByReason,"count_changed")
    end

    -- Sort deterministically BEFORE applying the 2,000-symbol Schema cap!
    sortSnapshots(matched)
    result.matchedTotal = #matched

    local maxAllowed = opts.maxSymbols or Schema.LIMITS.MAX_SYMBOLS_PER_PACK
    if #matched > maxAllowed then
        result.truncated = true
    end

    local customSet = {}
    local limit = #matched < maxAllowed and #matched or maxAllowed
    for i = 1, limit do
        local item = matched[i]
        result.items[i] = item
        if item.kind == "text" then
            result.textCount = result.textCount + 1
        else
            result.textureCount = result.textureCount + 1
            if not Exporter.VANILLA_SYMBOL_IDS[item.symbolId] and not customSet[item.symbolId] then
                customSet[item.symbolId] = true
                result.customIcons[#result.customIcons + 1] = item.symbolId
            end
        end
    end
    table.sort(result.customIcons)
    result.exportedCount = #result.items
    result.center = Exporter.computeSelectionCenter(ops, result.items)
    return result
end

-- =========================================================================
-- 3. Non-Vanilla Icon Attribution & Scope/Region Auto-Suggestion
-- =========================================================================

local function defaultGetSymbolDef(symbolId)
    if not MapSymbolDefinitions then
        return nil
    end
    local ok, def = pcall(function()
        local inst = MapSymbolDefinitions.getInstance()
        return inst and inst:getSymbolById(symbolId) or nil
    end)
    return ok and def or nil
end

local function collectActivatedModMetadata(overrideList)
    local out = {}
    if type(overrideList) == "table" then
        for i = 1, #overrideList do
            local m = overrideList[i]
            if type(m) == "table" and type(m.modId) == "string" and m.modId ~= "" then
                out[#out + 1] = {
                    modId = (m.modId:gsub("^\\+", "")),
                    name = m.name or m.modId,
                    workshopId = type(m.workshopId) == "string" and m.workshopId or "",
                }
            elseif type(m) == "string" and m ~= "" then
                local clean = (m:gsub("^\\+", ""))
                out[#out + 1] = { modId = clean, name = clean, workshopId = "" }
            end
        end
        return out
    end

    if type(getActivatedMods) ~= "function" then
        return out
    end
    local okList, listObj = pcall(getActivatedMods)
    if not okList or not listObj then
        return out
    end
    local okSize, sz = pcall(function() return listObj:size() end)
    if not okSize or type(sz) ~= "number" then
        return out
    end

    for i = 0, sz - 1 do
        local okGet, rawId = pcall(function() return listObj:get(i) end)
        if okGet and type(rawId) == "string" and rawId ~= "" then
            local clean = (rawId:gsub("^\\+", ""))
            local name = clean
            local wid = ""
            if type(getModInfoByID) == "function" then
                local okInfo, info = pcall(getModInfoByID, rawId)
                if not okInfo or not info then
                    okInfo, info = pcall(getModInfoByID, clean)
                end
                if okInfo and info then
                    local okN, n = safeCall(info, "getName")
                    if okN and type(n) == "string" and n ~= "" then name = n end
                    local okW, w = safeCall(info, "getWorkshopID")
                    if okW and type(w) == "string" and w:find("^[0-9]+$") then wid = w end
                end
            end
            out[#out + 1] = { modId = clean, name = name, workshopId = wid }
        end
    end
    return out
end

local function texturePathHasSegment(texPath, seg)
    if type(texPath) ~= "string" or texPath == "" or type(seg) ~= "string" or seg == "" then
        return false
    end
    local norm = "/" .. texPath:gsub("\\", "/"):lower() .. "/"
    return norm:find("/" .. seg:lower() .. "/", 1, true) ~= nil
end

-- Detects non-vanilla icons and attributes them ONLY from verified texturePath directory segments
-- and activated mod metadata (NEVER matches by symbolId substring and NEVER fabricates Workshop IDs) (P3.1 B3).
function Exporter.analyzeCustomIcons(items, opts)
    opts = opts or {}
    local getDef = type(opts.getSymbolDefFn) == "function" and opts.getSymbolDefFn or defaultGetSymbolDef
    local activeMods = collectActivatedModMetadata(opts.activatedMods)

    local activeByNorm = {}
    for i = 1, #activeMods do
        local m = activeMods[i]
        activeByNorm[ModIndex.normalizeModId(m.modId)] = m
    end

    local customSet = {}
    local customIds = {}
    for i = 1, #(items or {}) do
        local it = items[i]
        if it.kind == "texture" and it.symbolId and not Exporter.VANILLA_SYMBOL_IDS[it.symbolId] then
            if not customSet[it.symbolId] then
                customSet[it.symbolId] = true
                customIds[#customIds + 1] = it.symbolId
            end
        end
    end
    table.sort(customIds)

    local byModId = {} -- modId -> { modId, workshopId, name, symbolIds = {} }
    local unattributed = {}

    for _, sid in ipairs(customIds) do
        local def = getDef(sid)
        local texPath = ""
        if def then
            local okP, p = safeCall(def, "getTexturePath")
            if okP and type(p) == "string" then
                texPath = p
            end
        end
        local matchedMod = nil

        -- Strategy 1: Verified texturePath directory segment OR verified exact symbolId set of known Workshop icon mods
        for _, known in ipairs(Exporter.KNOWN_ICON_MODS) do
            local hit = false
            if texPath ~= "" then
                for _, seg in ipairs(known.pathSegments or {}) do
                    if texturePathHasSegment(texPath, seg) then
                        hit = true
                        break
                    end
                end
            end
            if not hit and known.exactSymbolIds and known.exactSymbolIds[sid] == true then
                hit = true
            end
            if hit then
                local activeRec = activeByNorm[ModIndex.normalizeModId(known.modId)]
                matchedMod = {
                    modId = activeRec and activeRec.modId or known.modId,
                    workshopId = (activeRec and activeRec.workshopId ~= "") and activeRec.workshopId or known.workshopId,
                    name = (activeRec and activeRec.name ~= "") and activeRec.name or known.name,
                }
                break
            end
        end

        -- Strategy 2: Verified texturePath directory segment matches an activated mod's modId
        if not matchedMod and texPath ~= "" then
            for _, m in ipairs(activeMods) do
                if #m.modId >= 4 and texturePathHasSegment(texPath, m.modId) then
                    matchedMod = m
                    break
                end
            end
        end

        if matchedMod then
            local bucket = byModId[matchedMod.modId]
            if not bucket then
                bucket = {
                    modId = matchedMod.modId,
                    workshopId = matchedMod.workshopId or "",
                    name = matchedMod.name or matchedMod.modId,
                    symbolIds = {},
                }
                byModId[matchedMod.modId] = bucket
            end
            bucket.symbolIds[#bucket.symbolIds + 1] = sid
        else
            unattributed[#unattributed + 1] = sid
        end
    end

    local requiredIconMods = {}
    for _, bucket in pairs(byModId) do
        table.sort(bucket.symbolIds)
        requiredIconMods[#requiredIconMods + 1] = bucket
    end
    table.sort(requiredIconMods, function(a, b) return a.modId < b.modId end)

    return {
        customIcons = customIds,
        requiredIconMods = requiredIconMods,
        unattributedIcons = unattributed,
    }
end

local function lookupLabelDisplayName(labelKey, fallbackEn)
    if type(labelKey) == "string" and labelKey ~= "" and type(getTextOrNull) == "function" then
        local ok, txt = pcall(getTextOrNull, labelKey)
        if ok and type(txt) == "string" and txt ~= "" then
            return txt
        end
    end
    return fallbackEn
end

-- Lists activated mod maps known in CML_Registry (for Export Modal scope selector).
local function localMapId(id)
    local clean = sanitizeAsciiId(id, "map")
    if clean == id and #clean <= 54 then return clean end
    -- Disambiguate IDs whose non-ASCII characters or punctuation were lost.
    local suffix = 0
    for i=1,#id do suffix = (suffix * 131 + string.byte(id,i)) % 1000000007 end
    return clean:sub(1,42) .. "_" .. tostring(suffix)
end

local function spatialMod(cx, cy)
    local owner = CML.MapIndex.at(cx,cy)
    if not owner then return nil end
    return CML.MapIndex.catalog(owner) or {
        id = localMapId(owner.modId), modIds = {owner.modId},
        workshopId = owner.workshopId or "", displayName = owner.title,
    }
end

function Exporter.getActivatedModMapChoices(activatedInput)
    local index = ModIndex.ensureIndex(activatedInput)
    local out = {}
    for _, modEntry in ipairs(Registry.mods or {}) do
        if ModIndex.isAnyActivated(modEntry.modIds, index) then
            -- Multi-town maps have one source name, independent of label text.
            local display = Registry.singleLine(MapNames.logical(modEntry.id) or modEntry.displayName or modEntry.id)
            out[#out + 1] = {
                id = modEntry.id,
                workshopId = modEntry.workshopId or "",
                modIds = modEntry.modIds,
                displayName = display,
            }
        end
    end
    local maps = CML.MapIndex.ensure()
    local seen = {}
    if maps then
        for _, entry in ipairs(maps.maps) do
            if entry.lots and not seen[entry.modId] and not CML.MapIndex.catalog(entry) then
                seen[entry.modId] = true
                out[#out+1] = { id=localMapId(entry.modId),
                    modIds={entry.modId}, workshopId=entry.workshopId or "", displayName=Registry.singleLine(entry.title or entry.modId) }
            end
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

-- The center of a whole-map scan is only a navigation hint. Even if all
-- symbols happen to be in one town, do not infer its activation policy.
function Exporter.suggestFullMap(center, localizedName)
    local title=localizedName or "Full Map"
    return {
        scopeType="global", modIds={}, workshopId="",
        regionId="full_map", regionNameEn="Full Map", regionNameCn=title,
        packId="full_map_pack", packNameEn="Full Map", packNameCn=title,
        center={x=center and center.x or 10680, y=center and center.y or 9850},
    }
end

-- Suggests scope ("mod" vs "vanilla"), regionId, and localized names from selection center.
function Exporter.suggestScopeFromCenter(cx, cy, activatedInput)
    cx = isFinite(cx) and cx or 10680
    cy = isFinite(cy) and cy or 9850
    local index = ModIndex.ensureIndex(activatedInput)

    -- 1. Check active mod maps in CML_Registry first (closest label within MOD_SCOPE_RADIUS)
    local bestMod = nil
    local bestModDistSq = Exporter.MOD_SCOPE_RADIUS * Exporter.MOD_SCOPE_RADIUS
    local bestModLabel = nil
    for _, modEntry in ipairs(Registry.mods or {}) do
        if ModIndex.isAnyActivated(modEntry.modIds, index) and not CML.MapIndex.hasFootprint(modEntry.modIds) then
            for _, lbl in ipairs(modEntry.labels or {}) do
                if isFinite(lbl.x) and isFinite(lbl.y) then
                    local dx = cx - lbl.x
                    local dy = cy - lbl.y
                    local d2 = dx * dx + dy * dy
                    if d2 <= bestModDistSq then
                        bestModDistSq = d2
                        bestMod = modEntry
                        bestModLabel = lbl
                    end
                end
            end
        end
    end

    local owner = spatialMod(cx,cy)
    if owner then bestMod, bestModLabel = owner, owner.labels and owner.labels[1] end
    if bestMod then
        local display = bestMod.displayName or lookupLabelDisplayName(bestModLabel and bestModLabel.key or nil, bestMod.id)
        local modIdsCopy = {}
        for i = 1, #(bestMod.modIds or {}) do
            modIdsCopy[i] = bestMod.modIds[i]
        end
        return {
            scopeType = "mod",
            modIds = modIdsCopy,
            workshopId = bestMod.workshopId or "",
            regionId = sanitizeAsciiId(bestMod.id, "mod_region"),
            regionNameEn = bestMod.id,
            regionNameCn = display,
            packId = sanitizeAsciiId(bestMod.id .. "_pack", "custom_pack"),
            packNameEn = bestMod.id .. " Pack",
            packNameCn = display,
            center = { x = math.floor(cx + 0.5), y = math.floor(cy + 0.5) },
        }
    end

    -- 2. Match nearest canonical B42 Kentucky vanilla town
    local bestTown = nil
    local bestTownDistSq = Exporter.VANILLA_TOWN_RADIUS * Exporter.VANILLA_TOWN_RADIUS
    for _, town in ipairs(Exporter.VANILLA_TOWNS) do
        local dx = cx - town.x
        local dy = cy - town.y
        local d2 = dx * dx + dy * dy
        if d2 <= bestTownDistSq then
            bestTownDistSq = d2
            bestTown = town
        end
    end

    if bestTown then
        local locName = lookupLabelDisplayName(bestTown.labelKey, bestTown.en)
        return {
            scopeType = "vanilla",
            modIds = {},
            workshopId = "",
            regionId = bestTown.id,
            regionNameEn = bestTown.en,
            regionNameCn = locName,
            packId = sanitizeAsciiId(bestTown.id .. "_pack", "custom_pack"),
            packNameEn = bestTown.en .. " Guide",
            packNameCn = locName,
            center = { x = math.floor(cx + 0.5), y = math.floor(cy + 0.5) },
        }
    end

    return {
        scopeType = "vanilla",
        modIds = {},
        workshopId = "",
        regionId = "custom_region",
        regionNameEn = "Custom Region",
        regionNameCn = "Custom Region",
        packId = "custom_label_pack",
        packNameEn = "Custom Label Pack",
        packNameCn = "Custom Label Pack",
        center = { x = math.floor(cx + 0.5), y = math.floor(cy + 0.5) },
    }
end

-- =========================================================================
-- 3b. P3.5a Incremental Merge, Version Bump & Auto Multi-Region Grouping
-- =========================================================================

function Exporter.bumpPatchVersion(versionStr)
    local s = type(versionStr) == "string" and (versionStr:gsub("^%s+", ""):gsub("%s+$", "")) or ""
    local maj, min, pat, suffix = s:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
    if maj and min and pat then
        return tostring(maj) .. "." .. tostring(min) .. "." .. tostring(tonumber(pat) + 1) .. (suffix or "")
    end
    local maj2, min2 = s:match("^(%d+)%.(%d+)$")
    if maj2 and min2 then
        return tostring(maj2) .. "." .. tostring(min2) .. ".1"
    end
    return "1.0.1"
end

-- Normalizes an existing validated PackSchema symbol into an Exporter snapshot table (pure copy).
function Exporter.packSymbolToSnapshot(sym, index)
    if type(sym) ~= "table" then
        return nil
    end
    if sym.kind ~= "text" and sym.kind ~= "texture" then
        return nil
    end
    if not isFinite(sym.x) or not isFinite(sym.y) then
        return nil
    end
    local hasColor = (sym.r ~= nil or sym.g ~= nil or sym.b ~= nil or sym.a ~= nil)
    if sym.hasColor == false then
        hasColor = false
    end
    local snap = {
        index = index or 0,
        kind = sym.kind,
        x = roundNumber(sym.x, 2),
        y = roundNumber(sym.y, 2),
        r = hasColor and roundNumber(sym.r or 0, 4) or 0,
        g = hasColor and roundNumber(sym.g or 0, 4) or 0,
        b = hasColor and roundNumber(sym.b or 0, 4) or 0,
        a = hasColor and roundNumber(sym.a ~= nil and sym.a or 1, 4) or 1,
        hasColor = hasColor,
        scale = (isFinite(sym.scale) and sym.scale > 0) and roundNumber(sym.scale, 4) or 1.0,
        rotation = isFinite(sym.rotation) and roundNumber(sym.rotation, 3) or 0.0,
        anchorX = isFinite(sym.anchorX) and roundNumber(sym.anchorX, 4) or 0.5,
        anchorY = isFinite(sym.anchorY) and roundNumber(sym.anchorY, 4) or 0.5,
        matchPerspective = sym.matchPerspective == true,
        applyZoom = sym.applyZoom ~= false,
        minZoom = isFinite(sym.minZoom) and roundNumber(sym.minZoom, 2) or 0.0,
        maxZoom = isFinite(sym.maxZoom) and roundNumber(sym.maxZoom, 2) or 24.0,
    }
    if snap.kind == "text" then
        if type(sym.text) ~= "string" or sym.text == "" then
            return nil
        end
        snap.text = sym.text
        snap.layerID = (type(sym.layerID) == "string" and sym.layerID ~= "") and sym.layerID or "text-note"
    else
        if type(sym.symbolId) ~= "string" or sym.symbolId == "" then
            return nil
        end
        snap.symbolId = sym.symbolId
    end
    return snap
end

-- Copies only merge-relevant provenance and mutability hints. IDs and array
-- order are intentionally excluded from source evidence.
local function copyMergeMeta(dst,src)
    if type(src)~="table" then return dst end
    for _,k in ipairs({"sourceKey","originKey","sourceId","originId","provenanceKey","provenance",
        "regionId","regionID","targetRegionId","areaId","locked","readOnly","readonly","canClientModify","lockedBy"}) do
        local v=src[k]
        if type(v)=="string" or type(v)=="number" or type(v)=="boolean" or type(v)=="table" then dst[k]=v end
    end
    return dst
end

-- Merges base region symbols with player-drawn items conservatively.
-- Automatic replacement requires exact text/layer or icon identity, one nearby
-- unclaimed candidate, compatible optional source/region evidence, and an
-- optional revalidation callback. Conflicts default to coexist and remain
-- inspectable in result.decisions. IDs and export order never prove origin.
function Exporter.mergeSymbols(baseRegionSymbols, playerItems, opts)
    opts = opts or {}
    local eps = (isFinite(opts.epsilon) and opts.epsilon >= 0) and opts.epsilon or Exporter.MERGE_EPSILON
    local ops = (type(opts.ops) == "table" and #opts.ops > 0) and opts.ops or nil

    local baseSnaps = {}
    local baseEligible = {}
    local skippedBase = {}
    for i = 1, #(baseRegionSymbols or {}) do
        local snap = Exporter.packSymbolToSnapshot(baseRegionSymbols[i], i)
        -- Incremental edits retain out-of-area points. A new pack copies only the selection.
        if snap and (not opts.clipBase or (ops and Exporter.containsPoint(ops, snap.x, snap.y))) then
            copyMergeMeta(snap, baseRegionSymbols[i])
            local idx = #baseSnaps + 1
            baseSnaps[idx] = snap
            baseEligible[idx] = (not ops) or Exporter.containsPoint(ops, snap.x, snap.y)
        elseif baseRegionSymbols[i] ~= nil then
            skippedBase[#skippedBase + 1] = { baseSourceIndex = i, reason = "invalid_or_clipped_base" }
        end
    end

    -- The conflict planner receives only eligible base candidates. This keeps
    -- clipBase behavior unchanged while making every decision deterministic.
    local eligibleBase = {}
    local eligibleToOriginal = {}
    for j = 1, #baseSnaps do
        if baseEligible[j] then
            eligibleBase[#eligibleBase + 1] = baseSnaps[j]
            eligibleToOriginal[#eligibleBase] = j
        end
    end
    local planOpts = {}
    for k,v in pairs(opts) do planOpts[k]=v end
    planOpts.epsilon = eps
    local plan = Conflicts.merge(eligibleBase, playerItems or {}, planOpts)

    -- Translate planner candidate indexes back to the normalized base array.
    local used = {}
    local decisions = {}
    local incoming = {}
    for _,d in ipairs(plan.decisions or {}) do
        if d.baseIndex then
            local normalized = eligibleToOriginal[d.baseIndex]
            d.baseEligibleIndex = d.baseIndex
            d.baseIndex = normalized
            if d.base then d.base = baseSnaps[normalized] end
            if normalized and d.action == Conflicts.ACTION_REPLACE then used[normalized] = true end
        end
        if type(d.candidates) == "table" then
            local candidateEligibleIndices = {}
            local candidateBaseIndices = {}
            local candidateSourceIndices = {}
            for _, eligibleIndex in ipairs(d.candidates) do
                candidateEligibleIndices[#candidateEligibleIndices + 1] = eligibleIndex
                local baseIndex = eligibleToOriginal[eligibleIndex]
                if baseIndex then
                    candidateBaseIndices[#candidateBaseIndices + 1] = baseIndex
                    candidateSourceIndices[#candidateSourceIndices + 1] = baseSnaps[baseIndex].index
                end
            end
            d.candidateEligibleIndices = candidateEligibleIndices
            d.candidateBaseIndices = candidateBaseIndices
            d.candidates = candidateSourceIndices
        end
        decisions[#decisions + 1] = d
        if d.player and (d.action == Conflicts.ACTION_REPLACE or d.action == Conflicts.ACTION_COEXIST) then
            incoming[#incoming + 1] = d.player
        end
    end

    local merged = {}
    for _,p in ipairs(incoming) do merged[#merged + 1] = p end
    local keptCount = 0
    for j = 1, #baseSnaps do
        if not used[j] then
            keptCount = keptCount + 1
            merged[#merged + 1] = baseSnaps[j]
        end
    end

    sortSnapshots(merged)
    local maxAllowed = opts.maxSymbols or Schema.LIMITS.MAX_SYMBOLS_PER_PACK
    local allowTruncate = (opts.allowTruncate ~= false)
    local overLimit = (#merged > maxAllowed)
    local truncated = overLimit and allowTruncate
    local limit = truncated and maxAllowed or #merged

    local items = {}
    local textCount = 0
    local textureCount = 0
    local customSet = {}
    local customIcons = {}
    for i = 1, limit do
        local it = merged[i]
        items[i] = it
        if it.kind == "text" then
            textCount = textCount + 1
        else
            textureCount = textureCount + 1
            if not Exporter.VANILLA_SYMBOL_IDS[it.symbolId] and not customSet[it.symbolId] then
                customSet[it.symbolId] = true
                customIcons[#customIcons + 1] = it.symbolId
            end
        end
    end
    table.sort(customIcons)

    local replacedCount = plan.replaced or 0
    local addedCount = #plan.accepted
    local skippedCount = plan.skipped or 0
    local coexistCount = plan.coexist or 0
    return {
        ok = true,
        complete = true,
        items = items,
        textCount = textCount,
        textureCount = textureCount,
        baseCount = #baseSnaps,
        keptCount = keptCount,
        addedCount = addedCount,
        replacedCount = replacedCount,
        matchedTotal = #merged,
        exportedCount = #items,
        overLimit = overLimit,
        truncated = truncated,
        readErrorCount = 0,
        customIcons = customIcons,
        center = Exporter.computeSelectionCenter(ops, items),
        decisions = decisions,
        conflicts = decisions,
        decisionCount = #decisions,
        coexistCount = coexistCount,
        skippedCount = skippedCount,
        automaticReplacedCount = plan.automaticReplaced or 0,
        explicitReplacedCount = plan.explicitReplaced or 0,
        skippedBase = skippedBase,
    }
end

-- Auto-groups whole-map items into multiple known mod-map / vanilla-town regions (plus fallback "misc_region").
function Exporter.groupItemsByKnownRegions(items, activatedInput, opts)
    opts = opts or {}
    local index = ModIndex.ensureIndex(activatedInput)
    local maxR = (isFinite(opts.radius) and opts.radius > 0) and opts.radius or Exporter.AUTO_GROUP_RADIUS
    local maxRSq = maxR * maxR
    local otherEn = (type(opts.otherAreasNameEn) == "string" and opts.otherAreasNameEn ~= "") and opts.otherAreasNameEn or "Other Areas"
    local otherCn = (type(opts.otherAreasNameCn) == "string" and opts.otherAreasNameCn ~= "") and opts.otherAreasNameCn or otherEn

    local activeModAnchors = {}
    for _, modEntry in ipairs(Registry.mods or {}) do
        if ModIndex.isAnyActivated(modEntry.modIds, index) and not CML.MapIndex.hasFootprint(modEntry.modIds) then
            for _, lbl in ipairs(modEntry.labels or {}) do
                if isFinite(lbl.x) and isFinite(lbl.y) then
                    activeModAnchors[#activeModAnchors + 1] = {
                        modEntry = modEntry,
                        label = lbl,
                        x = lbl.x,
                        y = lbl.y,
                    }
                end
            end
        end
    end

    local buckets = {}
    local bucketList = {}
    local function getOrCreateBucket(id, initFn)
        local b = buckets[id]
        if not b then
            b = initFn()
            buckets[id] = b
            bucketList[#bucketList + 1] = b
        end
        return b
    end

    for i = 1, #(items or {}) do
        local it = items[i]
        local bestMod = nil
        local bestModD2 = maxRSq
        for j = 1, #activeModAnchors do
            local a = activeModAnchors[j]
            local dx = it.x - a.x
            local dy = it.y - a.y
            local d2 = dx * dx + dy * dy
            if d2 <= bestModD2 then
                bestModD2 = d2
                bestMod = a
            end
        end

        local owner = spatialMod(it.x,it.y)
        if owner then bestMod = {modEntry=owner,label=owner.labels and owner.labels[1]} end
        if bestMod then
            local me = bestMod.modEntry
            local rid = sanitizeAsciiId(me.id, "mod_region")
            local b = getOrCreateBucket(rid, function()
                local display = me.displayName or lookupLabelDisplayName(bestMod.label and bestMod.label.key or nil, me.id)
                local modIdsCopy = {}
                for k = 1, #(me.modIds or {}) do modIdsCopy[k] = me.modIds[k] end
                return {
                    id = rid,
                    nameEn = me.id,
                    nameCn = display,
                    scopeType = "mod",
                    modIds = modIdsCopy,
                    workshopId = me.workshopId or "",
                    items = {},
                }
            end)
            b.items[#b.items + 1] = it
        else
            local bestTown = nil
            local bestTownD2 = maxRSq
            for _, town in ipairs(Exporter.VANILLA_TOWNS) do
                local dx = it.x - town.x
                local dy = it.y - town.y
                local d2 = dx * dx + dy * dy
                if d2 <= bestTownD2 then
                    bestTownD2 = d2
                    bestTown = town
                end
            end
            if bestTown then
                local b = getOrCreateBucket(bestTown.id, function()
                    local loc = lookupLabelDisplayName(bestTown.labelKey, bestTown.en)
                    return {
                        id = bestTown.id,
                        nameEn = bestTown.en,
                        nameCn = loc,
                        scopeType = "vanilla",
                        modIds = {},
                        workshopId = "",
                        items = {},
                    }
                end)
                b.items[#b.items + 1] = it
            else
                local b = getOrCreateBucket("misc_region", function()
                    return {
                        id = "misc_region",
                        nameEn = otherEn,
                        nameCn = otherCn,
                        scopeType = "vanilla",
                        modIds = {},
                        workshopId = "",
                        items = {},
                    }
                end)
                b.items[#b.items + 1] = it
            end
        end
    end

    table.sort(bucketList, function(a, b)
        if a.id == "misc_region" and b.id ~= "misc_region" then return false end
        if b.id == "misc_region" and a.id ~= "misc_region" then return true end
        return a.id < b.id
    end)

    for i = 1, #bucketList do
        local b = bucketList[i]
        sortSnapshots(b.items)
        b.center = Exporter.computeSelectionCenter(nil, b.items)
    end
    return bucketList
end

-- =========================================================================
-- 4. Clean Schema v1 DTO Builder & Pure Round-Trip JSON Exporter (I4)
-- =========================================================================

local function trimStr(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Shared by the comparison card and the wire encoder. A dense-map minimum
-- may also raise the maximum for a short-range item.
function Exporter.standardBounds(it,applyRecommended,minimum)
    local minZ,maxZ=it.minZoom or 0,it.maxZoom or 24
    local limit=tonumber(minimum) or Exporter.RECOMMENDED_MIN_ZOOM
    if applyRecommended and minZ<limit then minZ=limit;maxZ=math.max(maxZ,minZ) end
    return roundNumber(it.x,2),roundNumber(it.y,2),roundNumber(minZ,2),roundNumber(maxZ,2)
end
local function isValidPreservedSymbolId(id)
    return type(id) == "string" and id ~= "" and #id <= Schema.LIMITS.MAX_ID_LENGTH
        and id:match("^[A-Za-z0-9_%.%-]+$") ~= nil
end

local function buildSymbolsArrayDto(items, applyRecMinZoom, recMinZoom)
    local symbolsArr = Json.array()
    local reservedIds = {}
    local assignedIds = {}
    for i = 1, #(items or {}) do
        local it = items[i]
        local candidate = it and it.origId
        if isValidPreservedSymbolId(candidate) and not reservedIds[candidate] then
            reservedIds[candidate] = true
            assignedIds[i] = candidate
        end
    end
    local textIdx = 0
    local iconIdx = 0
    local function nextGeneratedId(prefix, counter)
        local n = counter
        while true do
            n = n + 1
            local id = string.format("%s_%03d", prefix, n)
            if not reservedIds[id] then
                reservedIds[id] = true
                return id, n
            end
        end
    end
    for i = 1, #(items or {}) do
        local it = items[i]
        local x,y,minZ,maxZ=Exporter.standardBounds(it,applyRecMinZoom,recMinZoom)
        local symDto = Json.object({
            kind = it.kind,
            x = x,
            y = y,
            scale = it.scale or 1.0,
        })

        if it.kind == "text" then
            if assignedIds[i] then
                symDto.id = assignedIds[i]
            else
                symDto.id, textIdx = nextGeneratedId("txt", textIdx)
            end
            symDto.text = it.text
            if it.layerID and it.layerID ~= "" and it.layerID ~= "text-note" then
                symDto.layerID = it.layerID
            end
        else
            if assignedIds[i] then
                symDto.id = assignedIds[i]
            else
                symDto.id, iconIdx = nextGeneratedId("ico", iconIdx)
            end
            symDto.symbolId = it.symbolId
        end

        if it.rotation and it.rotation ~= 0 then symDto.rotation = it.rotation end
        if it.anchorX and it.anchorX ~= 0.5 then symDto.anchorX = it.anchorX end
        if it.anchorY and it.anchorY ~= 0.5 then symDto.anchorY = it.anchorY end
        if it.matchPerspective == true then symDto.matchPerspective = true end
        if it.applyZoom == false then symDto.applyZoom = false end
        if minZ and minZ > 0 then symDto.minZoom = roundNumber(minZ, 2) end
        if maxZ and maxZ < 24.0 then symDto.maxZoom = roundNumber(maxZ, 2) end
        if it.hasColor ~= false then
            symDto.r = it.r
            symDto.g = it.g
            symDto.b = it.b
            if it.a ~= nil and it.a ~= 1 then
                symDto.a = it.a
            end
        end

        symbolsArr[#symbolsArr + 1] = symDto
    end
    return symbolsArr
end

-- I1: Lossless Schema DTO deep-clone for unmodified regions (preserves exact floats & defaultEnabled, strips runtime fields).
local function cloneExistingSymbolDto(s, idx)
    if type(s) ~= "table" or (s.kind ~= "text" and s.kind ~= "texture") then
        return nil
    end
    local dto = Json.object({
        id = (type(s.id) == "string" and s.id ~= "") and s.id or string.format("sym_%03d", idx or 1),
        kind = s.kind,
        x = s.x,
        y = s.y,
    })
    if s.kind == "text" then
        dto.text = s.text
        if type(s.layerID) == "string" and s.layerID ~= "" and s.layerID ~= "text-note" then
            dto.layerID = s.layerID
        end
    else
        dto.symbolId = s.symbolId
    end
    if s.scale ~= nil then dto.scale = s.scale end
    if s.rotation ~= nil and s.rotation ~= 0 then dto.rotation = s.rotation end
    if s.anchorX ~= nil and s.anchorX ~= 0.5 then dto.anchorX = s.anchorX end
    if s.anchorY ~= nil and s.anchorY ~= 0.5 then dto.anchorY = s.anchorY end
    if s.matchPerspective == true then dto.matchPerspective = true end
    if s.applyZoom == false then dto.applyZoom = false end
    if s.minZoom ~= nil and s.minZoom > 0 then dto.minZoom = s.minZoom end
    if s.maxZoom ~= nil and s.maxZoom < 24.0 then dto.maxZoom = s.maxZoom end
    local keepColor = (s.hasColor ~= false) and (s.r ~= nil or s.g ~= nil or s.b ~= nil or s.a ~= nil)
    if keepColor then
        dto.r = s.r
        dto.g = s.g
        dto.b = s.b
        if s.a ~= nil and s.a ~= 1 then
            dto.a = s.a
        end
    end
    return dto
end

local function cloneExistingRegionDto(reg)
    local nameEn = (type(reg.name) == "table" and trimStr(reg.name.en)) or (type(reg.name) == "string" and trimStr(reg.name)) or reg.id
    local nameCn = (type(reg.name) == "table" and trimStr(reg.name.cn)) or nameEn
    if nameEn == "" then nameEn = reg.id end
    if nameCn == "" then nameCn = nameEn end

    local scopeType = (reg.scope and reg.scope.type) or "vanilla"
    local modIdsArr = Json.array()
    if scopeType == "mod" and reg.scope and reg.scope.modIds then
        for _, m in ipairs(reg.scope.modIds) do
            modIdsArr[#modIdsArr + 1] = m
        end
    end
    local scopeObj = Json.object({
        type = scopeType,
        modIds = modIdsArr,
    })
    if reg.scope and reg.scope.center and isFinite(reg.scope.center.x) and isFinite(reg.scope.center.y) then
        scopeObj.center = Json.object({
            x = reg.scope.center.x,
            y = reg.scope.center.y,
        })
    end
    if scopeType == "mod" and reg.scope and type(reg.scope.workshopId) == "string" and reg.scope.workshopId ~= "" then
        scopeObj.workshopId = reg.scope.workshopId
    end

    local symArr = Json.array()
    for i = 1, #(reg.symbols or {}) do
        local dto = cloneExistingSymbolDto(reg.symbols[i], i)
        if dto then
            symArr[#symArr + 1] = dto
        end
    end

    local regDto = Json.object({
        id = reg.id,
        name = Json.object({ en = nameEn, cn = nameCn }),
        scope = scopeObj,
        symbols = symArr,
    })
    if type(reg.defaultEnabled) == "boolean" then
        regDto.defaultEnabled = reg.defaultEnabled
    end
    return regDto, #symArr
end

local function buildSingleRegionDto(regionId, nameEn, nameCn, scopeType, modIds, workshopId, center, items, applyRecMinZoom, recMinZoom)
    local rid = trimStr(regionId)
    if rid == "" then
        return nil, "regionId is required"
    end
    local rEn = trimStr(nameEn)
    local rCn = trimStr(nameCn)
    if rEn == "" and rCn == "" then
        rEn, rCn = rid, rid
    elseif rEn == "" then
        rEn = rCn
    elseif rCn == "" then
        rCn = rEn
    end

    local st = scopeType or "vanilla"
    local modIdsArr = Json.array()
    if st == "mod" then
        for _, rawMid in ipairs(modIds or {}) do
            local cleanMid = trimStr(rawMid):gsub("^\\+", "")
            if cleanMid ~= "" then
                modIdsArr[#modIdsArr + 1] = cleanMid
            end
        end
        if #modIdsArr == 0 then
            return nil, "mod scope requires at least one non-empty modId"
        end
    end

    local ctr = center or Exporter.computeSelectionCenter(nil, items)
    local scopeObj = Json.object({
        type = st,
        modIds = modIdsArr,
        center = Json.object({
            x = roundNumber(ctr.x or 0, 2),
            y = roundNumber(ctr.y or 0, 2),
        }),
    })
    local wid = trimStr(workshopId)
    if st == "mod" and wid ~= "" then
        scopeObj.workshopId = wid
    end

    local symbolsArr = buildSymbolsArrayDto(items, applyRecMinZoom, recMinZoom)
    return Json.object({
        id = rid,
        name = Json.object({ en = rEn, cn = rCn }),
        scope = scopeObj,
        symbols = symbolsArr,
    }), nil
end

local function mergeRequiredIconModsForRegions(regionsArr, baseReqMods, extraReqMods,canvasItems)
    local usedIcons = {}
    for i = 1, #regionsArr do
        local syms = regionsArr[i].symbols or {}
        for j = 1, #syms do
            local s = syms[j]
            if s.kind == "texture" and s.symbolId and not Exporter.VANILLA_SYMBOL_IDS[s.symbolId] then
                usedIcons[s.symbolId] = true
            end
        end
    end

    for _,it in ipairs(canvasItems or {}) do
        if it.kind=="icon" and it.symbolId and not Exporter.VANILLA_SYMBOL_IDS[it.symbolId] then usedIcons[it.symbolId]=true end
    end
    local byModId = {}
    local function ingest(list)
        if type(list) ~= "table" then return end
        for _, rm in ipairs(list) do
            if type(rm) == "table" and type(rm.modId) == "string" and rm.modId ~= "" then
                for _, sid in ipairs(rm.symbolIds or {}) do
                    if usedIcons[sid] then
                        local b = byModId[rm.modId]
                        if not b then
                            b = {
                                modId = rm.modId,
                                name = (type(rm.name) == "string" and rm.name ~= "") and rm.name or rm.modId,
                                workshopId = (type(rm.workshopId) == "string") and rm.workshopId or "",
                                symbolSet = {},
                                symbolIds = {},
                            }
                            byModId[rm.modId] = b
                        elseif b.workshopId == "" and type(rm.workshopId) == "string" and rm.workshopId ~= "" then
                            b.workshopId = rm.workshopId
                        end
                        if not b.symbolSet[sid] then
                            b.symbolSet[sid] = true
                            b.symbolIds[#b.symbolIds + 1] = sid
                        end
                    end
                end
            end
        end
    end

    ingest(extraReqMods)
    ingest(baseReqMods)

    local sortedMods = {}
    for _, b in pairs(byModId) do
        table.sort(b.symbolIds)
        sortedMods[#sortedMods + 1] = b
    end
    table.sort(sortedMods, function(a, b) return a.modId < b.modId end)

    local reqArr = Json.array()
    for _, b in ipairs(sortedMods) do
        local sids = Json.array()
        for _, sid in ipairs(b.symbolIds) do
            sids[#sids + 1] = sid
        end
        if #sids > 0 then
            local entry = Json.object({
                modId = b.modId,
                name = b.name,
                symbolIds = sids,
            })
            if b.workshopId ~= "" then
                entry.workshopId = b.workshopId
            end
            reqArr[#reqArr + 1] = entry
        end
    end
    return reqArr
end

-- Builds a PURE Schema v1 DTO (never includes Schema.validatePack runtime fields like regionsById/symbolCount!).
-- Supports single-region export, whole-map multi-region grouping (`meta.multiRegions`),
-- and incremental update into an existing pack (`meta.basePack` + `meta.targetRegionId`) preserving all other regions!
Exporter.cloneRegion = cloneExistingRegionDto
Exporter.dependenciesFor = mergeRequiredIconModsForRegions

function Exporter.buildPackDto(items, meta)
    meta = meta or {}
    local packId = trimStr(meta.packId)
    if packId == "" then
        return nil, "packId is required"
    end

    local packNameEn = trimStr(meta.packNameEn)
    local packNameCn = trimStr(meta.packNameCn)
    if packNameEn == "" and packNameCn == "" then
        packNameEn = packId
        packNameCn = packId
    elseif packNameEn == "" then
        packNameEn = packNameCn
    elseif packNameCn == "" then
        packNameCn = packNameEn
    end

    local applyRecMinZoom = meta.applyRecommendedMinZoom == true
    local recMinZoom = tonumber(meta.recommendedMinZoom) or Exporter.RECOMMENDED_MIN_ZOOM
    local regionsArr = Json.array()
    local totalSymbols = 0

    if type(meta.multiRegions) == "table" and #meta.multiRegions > 0 then
        for i = 1, #meta.multiRegions do
            local gr = meta.multiRegions[i]
            if type(gr.items) == "table" and #gr.items > 0 then
                local regDto, regErr = buildSingleRegionDto(
                    gr.id, gr.nameEn, gr.nameCn,
                    gr.scopeType, gr.modIds, gr.workshopId, gr.center,
                    gr.items, applyRecMinZoom, recMinZoom
                )
                if not regDto then
                    return nil, regErr
                end
                regionsArr[#regionsArr + 1] = regDto
                totalSymbols = totalSymbols + #regDto.symbols
            end
        end
        if #regionsArr == 0 then
            return nil, "no symbols selected for export"
        end
    else
        if type(items) ~= "table" or (#items==0 and not (meta.guideItems and #meta.guideItems>0)) then
            return nil, "no symbols selected for export"
        end
        local newRegDto, regErr = buildSingleRegionDto(
            meta.regionId, meta.regionNameEn, meta.regionNameCn,
            meta.scopeType, meta.modIds, meta.workshopId, meta.center,
            items, applyRecMinZoom, recMinZoom
        )
        if not newRegDto then
            return nil, regErr
        end

        if type(meta.basePack) == "table" and type(meta.basePack.regions) == "table" then
            local targetRid = trimStr(meta.targetRegionId)
            if targetRid == "" then
                targetRid = newRegDto.id
            end
            local replacedTarget = false
            local seenRegionIds = {}
            for _, origReg in ipairs(meta.basePack.regions) do
                if origReg.id == targetRid then
                    if not replacedTarget then
                        if seenRegionIds[newRegDto.id] then
                            return nil, "duplicate region id in incremental update: " .. tostring(newRegDto.id)
                        end
                        seenRegionIds[newRegDto.id] = true
                        regionsArr[#regionsArr + 1] = newRegDto
                        totalSymbols = totalSymbols + #newRegDto.symbols
                        replacedTarget = true
                    end
                else
                    if origReg.id == newRegDto.id then
                        return nil, "region id collides with another region in base pack: " .. tostring(newRegDto.id)
                    end
                    seenRegionIds[origReg.id] = true
                    local cloned, cnt = cloneExistingRegionDto(origReg)
                    regionsArr[#regionsArr + 1] = cloned
                    totalSymbols = totalSymbols + cnt
                end
            end
            if not replacedTarget then
                regionsArr[#regionsArr + 1] = newRegDto
                totalSymbols = totalSymbols + #newRegDto.symbols
            end
        else
            regionsArr[#regionsArr + 1] = newRegDto
            totalSymbols = totalSymbols + #newRegDto.symbols
        end
    end

    if totalSymbols > Schema.LIMITS.MAX_SYMBOLS_PER_PACK then
        return nil, "total symbols across all regions exceed limit ("
            .. tostring(totalSymbols) .. " > " .. tostring(Schema.LIMITS.MAX_SYMBOLS_PER_PACK) .. ")"
    end

    local dto = Json.object({
        schemaVersion = Schema.SUPPORTED_VERSION,
        packId = packId,
        name = Json.object({ en = packNameEn, cn = packNameCn }),
        author = trimStr(meta.author),
        version = trimStr(meta.version) ~= "" and trimStr(meta.version) or "1.0.0",
        regions = regionsArr,
    })
    if type(meta.basePack) == "table" and type(meta.basePack.defaultEnabled) == "boolean" then
        dto.defaultEnabled = meta.basePack.defaultEnabled
    end

    local baseReq = (type(meta.basePack) == "table") and meta.basePack.requiredIconMods or nil
    local reqArr = mergeRequiredIconModsForRegions(regionsArr, baseReq, meta.requiredIconMods,meta.guideItems)
    if #reqArr > 0 then
        dto.requiredIconMods = reqArr
    end

    return dto, nil
end

-- Pure export pipeline (I4): DTO -> Schema.validatePack -> Json.encode -> size cap -> round-trip decode & validate.
-- Never touches local storage or disk budgets, so copying valid JSON always works even if local storage is full/unavailable.
function Exporter.exportToJson(items, meta)
    local dto, dtoErr = Exporter.buildPackDto(items, meta)
    if not dto then
        return nil, dtoErr, nil
    end

    local validated1, valErr1 = Schema.validatePack(dto)
    if not validated1 then
        return nil, "schema validation failed: " .. tostring(valErr1), dto
    end

    local encoded, encErr = Json.encode(dto)
    if not encoded then
        return nil, "JSON encode failed: " .. tostring(encErr), dto
    end

    if #encoded > Schema.LIMITS.MAX_FILE_CHARS then
        return nil, "exported JSON exceeds max file size limit (" .. tostring(#encoded) .. " > " .. tostring(Schema.LIMITS.MAX_FILE_CHARS) .. " chars)", dto
    end

    -- Round-trip verification guarantees every exported string is 100% importable
    local decoded, decErr = Json.decode(encoded, {
        maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
        maxLength = Schema.LIMITS.MAX_FILE_CHARS,
    })
    if not decoded then
        return nil, "round-trip JSON decode failed: " .. tostring(decErr), dto
    end
    local validated2, valErr2 = Schema.validatePack(decoded)
    if not validated2 then
        return nil, "round-trip schema validation failed: " .. tostring(valErr2), dto
    end

    return encoded, nil, dto
end

CML.PackExporter = Exporter

return Exporter
