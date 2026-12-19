if package and package.path then package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path end
local Visibility = require("CML_MapVisibility")
local passed = 0
local function eq(a,b,msg)
    if a ~= b then error(msg .. " expected=" .. tostring(b) .. " got=" .. tostring(a)) end
    passed = passed + 1
end
local button = { visible = false }
function button:getIsVisible() return self.visible end
local ui = { _cmlPacksBtn = button }
eq(Visibility.paused(ui), true, "hidden map button pauses map input")
button.visible = true
local toolbar = { visible = true }
function toolbar:isVisible() return self.visible end
local session = { active = true, toolbar = toolbar, drag = { x = 1 }, middlePan = { x = 2 }, middleHeld = true, ops = { 1 }, penVertices = { 2 } }
ui._cmlSelectionSession = session
eq(Visibility.editorPaused(ui, session), false, "visible editor remains active")
toolbar.visible = false
eq(Visibility.editorPaused(ui, session), true, "hidden editor pauses map input")
eq(session.drag, nil, "hidden editor clears drag")
eq(session.middlePan, nil, "hidden editor clears middle pan")
eq(#session.ops, 1, "hidden editor keeps committed transaction")
eq(#session.penVertices, 1, "hidden editor keeps pen draft")
button.visible = true
eq(Visibility.paused(ui), false, "restored map button resumes map input")
print("P3.15 visibility tests passed: " .. tostring(passed))
