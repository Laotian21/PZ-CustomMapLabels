-- Shared native button palette. No map, editor or storage dependencies.
local Theme={}
local function color(r,g,b,a) return {r=r,g=g,b=b,a=a or 1} end

Theme.color=color
function Theme.paint(b,role)
    if not b then return end
    local primary=role=="primary"
    local selected=role=="selected"
    local danger=role=="danger"
    b.backgroundColor=primary and color(0.09,0.37,0.31)
        or selected and color(0.12,0.29,0.31) or danger and color(0.30,0.15,0.15)
        or color(0.105,0.145,0.17)
    b.backgroundColorMouseOver=primary and color(0.12,0.49,0.40)
        or danger and color(0.44,0.19,0.18) or color(0.16,0.28,0.31)
    b.borderColor=(primary or selected) and color(0.32,0.73,0.62,0.85)
        or danger and color(0.78,0.39,0.34,0.64) or color(0.42,0.55,0.59,0.52)
    b.textColor=color(0.94,0.97,0.97)
    -- ISButton:setEnable restores cached colors. Do not let a previous
    -- mode overwrite the new role when the button is enabled again.
    if b.borderColorEnabled then
        local edge,fill=b.borderColor,b.backgroundColor
        b.borderColorEnabled=color(edge.r,edge.g,edge.b,edge.a)
        b.backgroundColorEnabled=color(fill.r,fill.g,fill.b,fill.a)
    end
end

return Theme
