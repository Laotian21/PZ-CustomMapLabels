-- Verify case-sensitive requests and tinting in Kahlua. Lua 5.1 CI also
-- checks the actual PNG headers in the release tree without a game install.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Assets=require("CML_ThemeAssets")
local Theme=require("CML_Theme")
local names={"line","polyline","polygon","ellipse","circle","triangle","regular","square",
    "note","number","callout","marquee","styles","smartSnap","guides","measure",
    "guideList","bracketNote","verticalShop","multi","objects","arrange","clearSelection","cycle",
    "group","ungroup","back","closePath","save","tools","whole","selectedOnly","rotate","eyedropper"}
local expected,draws=nil,0
function getTexture(path)
    if path==expected then return {path=path} end
end
local ui={}
function ui:drawTextureScaled(t,x,y,w,h,a,r,g,b)
    assert(t.path==expected and x==5 and y==7 and w==h)
    assert(a==.8 and r==.2 and g==.3 and b==.4)
    draws=draws+1
end
assert(Theme.setPreset("obsidian"))
for _,size in ipairs({16,24,32}) do
    local seen={}
    for _,name in ipairs(names) do
        expected="media/ui/cml/icons/"..size.."/"..name..".png"
        if io and io.open then
            local f=assert(io.open("src/CustomMapLabels/42/"..expected,"rb"))
            local raw=f:read("*a");f:close()
            assert(raw:sub(1,8)=="\137PNG\r\n\26\n" and raw:sub(13,16)=="IHDR",expected)
            assert(raw:sub(17,26)==string.char(0,0,0,size,0,0,0,size,8,6),expected)
            assert(not seen[raw],"duplicate icon "..name);seen[raw]=true
        end
        assert(Assets.iconReady(name,size),expected)
        assert(Assets.drawIcon(ui,name,5,7,size,{r=.2,g=.3,b=.4,a=.8}))
    end
end
assert(draws==3*#names and not Assets.iconReady("missing",24))
assert(Theme.setPreset("classic_vanilla"))
assert(not Assets.iconReady("measure",32) and not Assets.drawIcon(ui,"measure",5,7,32))
print(draws.." canvas icons, tinting, exact paths and classic fallback passed")
