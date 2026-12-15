-- CustomMapLabels v3.0 — Optional World Map Right-Click Coordinate Picker & Symbol Inspector

local Options = require("CML_Options")
local Engine = require("CML_Engine")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local DebugTool = {}
DebugTool._installed = false

local INSPECT_RADIUS = 350

local function copyToClipboard(text)
    if Clipboard and type(Clipboard.setClipboard) == "function" then
        Clipboard.setClipboard(text)
    end
    print("[CustomMapLabels][Debug] Copied:\n" .. text)
end

function DebugTool.formatJsonSnippet(worldX, worldY, zoom)
    local x = math.floor(worldX + 0.5)
    local y = math.floor(worldY + 0.5)
    return string.format(
        '{\n  "key": "MapLabel_TODO",\n  "x": %d,\n  "y": %d,\n  "type": "Town",\n  "scale": 3.0,\n  "text": { "en": "TODO", "cn": "TODO" }\n}',
        x, y
    )
end

function DebugTool.formatLuaSnippet(worldX, worldY)
    local x = math.floor(worldX + 0.5)
    local y = math.floor(worldY + 0.5)
    return string.format(
        '{ key = "MapLabel_TODO", x = %d, y = %d, type = "Town", scale = 3.0 },',
        x, y
    )
end

function DebugTool.inspectNearbySymbols(mapUI, worldX, worldY)
    if not mapUI or not mapUI.javaObject then
        return
    end
    local mapAPI = mapUI.javaObject:getAPIv3()
    if not mapAPI then
        return
    end
    local symAPI = mapAPI:getSymbolsAPIv2()
    if not symAPI then
        return
    end

    local zoom = mapAPI.getZoomF and mapAPI:getZoomF() or 0
    print(string.format(
        "[CustomMapLabels][Debug] Inspecting symbols within %d tiles of (x=%d, y=%d, zoom=%.2f):",
        INSPECT_RADIUS, math.floor(worldX + 0.5), math.floor(worldY + 0.5), zoom
    ))

    local found = 0
    for i = 0, symAPI:getSymbolCount() - 1 do
        local sym = symAPI:getSymbolByIndex(i)
        if sym and sym:isText() then
            local sx = sym:getWorldX()
            local sy = sym:getWorldY()
            local dx = sx - worldX
            local dy = sy - worldY
            if (dx * dx + dy * dy) <= (INSPECT_RADIUS * INSPECT_RADIUS) then
                found = found + 1
                print(string.format(
                    "  #%d text=%q layer=%q pos=(%d,%d) scale=%.3f rot=%.1f zoom=[%.1f..%.1f] user=%s",
                    i,
                    tostring(sym:getUntranslatedText()),
                    tostring(sym:getLayerID()),
                    math.floor(sx + 0.5),
                    math.floor(sy + 0.5),
                    sym:getScale(),
                    sym:getRotation(),
                    sym:getMinZoom(),
                    sym:getMaxZoom(),
                    tostring(sym:isUserDefined())
                ))
            end
        end
    end

    if found == 0 then
        print("[CustomMapLabels][Debug] No text symbols found within radius.")
    end
end

function DebugTool.install()
    if DebugTool._installed then
        return true
    end
    if not ISWorldMap or type(ISWorldMap.onRightMouseUp) ~= "function" then
        return false
    end

    local origOnRightMouseUp = ISWorldMap.onRightMouseUp
    function ISWorldMap:onRightMouseUp(x, y, ...)
        local isPrivileged = (getDebug and getDebug())
            or (isClient and isClient() and getAccessLevel and getAccessLevel() == "admin")
        local handled = origOnRightMouseUp(self, x, y, ...)

        -- In normal mode, origOnRightMouseUp only returns true when symbolsUI handled a symbol click
        if not isPrivileged and handled then
            return true
        end

        local enabled = Options.isDebugPickerEnabled() or (getDebug and getDebug())
        if not enabled then
            return handled
        end

        if not self.mapAPI or not ISContextMenu then
            return handled
        end
        if MainScreen and MainScreen.instance and not MainScreen.instance.inGame then
            return handled
        end

        local playerNum = self.playerNum or 0
        local context = ISContextMenu.get(playerNum, x + self:getAbsoluteX(), y + self:getAbsoluteY())
        if not context then
            return handled
        end

        local worldX = self.mapAPI:uiToWorldX(x, y)
        local worldY = self.mapAPI:uiToWorldY(x, y)
        local zoom = self.mapAPI.getZoomF and self.mapAPI:getZoomF() or 0
        local ix = math.floor(worldX + 0.5)
        local iy = math.floor(worldY + 0.5)
        local zoomStr = string.format("%.1f", zoom)

        local rootOpt = context:addOption(getText("UI_CML_Debug_MenuTitle"))
        local sub = ISContextMenu:getNew(context)
        context:addSubMenu(rootOpt, sub)

        sub:addOption(
            getText("UI_CML_Debug_CopyJson", ix, iy, zoomStr),
            self,
            function()
                copyToClipboard(DebugTool.formatJsonSnippet(worldX, worldY, zoom))
            end
        )

        sub:addOption(
            getText("UI_CML_Debug_CopyLua", ix, iy),
            self,
            function()
                copyToClipboard(DebugTool.formatLuaSnippet(worldX, worldY))
            end
        )

        sub:addOption(
            getText("UI_CML_Debug_InspectNearby"),
            self,
            function()
                DebugTool.inspectNearbySymbols(self, worldX, worldY)
            end
        )

        sub:addOption(
            getText("UI_CML_Debug_ForceSync"),
            self,
            function()
                Engine.sync(self)
            end
        )

        return true
    end

    DebugTool._installed = true
    return true
end

CML.DebugTool = DebugTool

DebugTool.install()
if Events and Events.OnGameBoot then
    Events.OnGameBoot.Add(DebugTool.install)
end

return DebugTool
