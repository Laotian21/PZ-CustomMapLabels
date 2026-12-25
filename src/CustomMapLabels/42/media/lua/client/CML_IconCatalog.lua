-- CML P3.25 icon catalog. Read-only bridge to B42 MapSymbolDefinitions.
-- The registry never mutates vanilla definitions and never guesses texture paths.
local Catalog={}
Catalog.VERSION=1
Catalog._items={}
Catalog._recent={}
Catalog._favorites={}
Catalog._colors={}

local vanilla={
"ArrowEast","ArrowNorth","ArrowSouth","ArrowWest","ArrowNorthWest","ArrowNorthEast","ArrowSouthWest","ArrowSouthEast",
"Apple","Asterisk","Axe","Boat","Burger","Checkmark","Club","Diamond","Heart","Spade","Cross","DollarSign","Exclamation",
"FaceDead","FaceHappy","FaceSad","Fire","Fish","Garbage","Gears","Gun","House","KnifeFork","Leaf","Lightning","Lock",
"MedCross","Moon","Circle","Pill","Question","Radiation","Skull","Star","Sun","Target","Tent","Trap","Waves","Wrench","X","Z","VHS",
"Triangle","Tree","Tire","SteeringWheel","Snowflake","Skyscraper","Shirt","Sheep","Rabbit","Cow","Deer","Pig","Chicken","Rodent","Raccoon","Turkey","Bird","Police","Pawprint","Lightbulb","Ladder","Knife","Key","Heartbroken","Hammer","Furnace","Fuel","Flower","Eye","Egg","Door","CrossedSwords","Columns","Bullets","Book","Bomb","Bed","Baseball","Armor","Anvil"
}

local builtin={}
for _,id in ipairs(vanilla) do builtin[id]=true end
function Catalog.builtin(id) return builtin[id]==true end

local function category(id)
    local s=id:lower()
    if s:find("arrow") or s=="x" or s=="z" or s:find("triangle") then return "navigation" end
    if s:find("animal") or s:find("bird") or s:find("cow") or s:find("pig") or s:find("sheep") or s:find("rabbit") or s:find("deer") or s:find("chicken") or s:find("rodent") or s:find("raccoon") or s:find("turkey") then return "nature" end
    if s:find("weapon") or s:find("gun") or s:find("knife") or s:find("hammer") or s:find("axe") or s:find("sword") or s:find("armor") then return "survival" end
    if s:find("house") or s:find("door") or s:find("bed") or s:find("furnace") or s:find("fuel") or s:find("ladder") then return "place" end
    return "general"
end

local function defFor(id)
    if not MapSymbolDefinitions or not MapSymbolDefinitions.getInstance then return nil end
    local ok,d=pcall(function() return MapSymbolDefinitions.getInstance():getSymbolById(id) end)
    return ok and d or nil
end

local function inspect(id,meta)
    local d=defFor(id)
    local texture=nil
    if d and d.getTexturePath then
        local ok,v=pcall(function() return d:getTexturePath() end)
        if ok and type(v)=="string" then texture=v end
    end
    local tab=nil
    if d and d.getTab then local ok,v=pcall(function() return d:getTab() end);if ok and type(v)=="string" and v~="" then tab=v end end
    local item={id=id,label=(meta and meta.label) or id,tab=tab,category=(meta and meta.category) or tab or category(id),source=(meta and meta.source) or "vanilla",texturePath=texture,available=d~=nil,missing=d==nil,overridden=(meta and meta.overridden)==true}
    if d and d.getWidth then local ok,v=pcall(function() return d:getWidth() end); if ok then item.width=v end end
    if d and d.getHeight then local ok,v=pcall(function() return d:getHeight() end); if ok then item.height=v end end
    return item
end

function Catalog.register(id,meta)
    if type(id)~="string" or id=="" or #id>128 or id:find("[%c/\\]") then return false,"invalid_id" end
    local old=Catalog._items[id]
    local item=inspect(id,meta)
    if old and old.source~=item.source then item.overridden=true end
    Catalog._items[id]=item
    return true,item
end

function Catalog.refresh(extra)
    for _,id in ipairs(vanilla) do Catalog.register(id,{source="vanilla"}) end
    if type(extra)=="table" then for _,id in ipairs(extra) do Catalog.register(id,{source="third_party"}) end end
    local inst=nil
    if MapSymbolDefinitions and MapSymbolDefinitions.getInstance then
        local ok,v=pcall(function() return MapSymbolDefinitions.getInstance() end)
        if ok then inst=v end
    end
    if inst then
        -- B42 uses a zero-based registry, including definitions added by mods.
        if inst.getSymbolCount and inst.getSymbolByIndex then
            local ok,n=pcall(function() return inst:getSymbolCount() end)
            if ok and type(n)=="number" then
                local seen={}
                for i=0,n-1 do
                    local read,id=pcall(function() return inst:getSymbolByIndex(i):getId() end)
                    if read and type(id)=="string" then
                        local old=Catalog._items[id]
                        local source=builtin[id] and "vanilla" or "third_party"
                        Catalog.register(id,{source=source,overridden=seen[id] or (old and old.overridden)})
                        seen[id]=true
                    end
                end
                return Catalog.list()
            end
        end
        local list=nil
        for _,name in ipairs({"getSymbolIds","getAllSymbolIds","getSymbols"}) do
            if type(inst[name])=="function" then local ok,v=pcall(function() return inst[name](inst) end); if ok and type(v)=="table" then list=v;break end end
        end
        if list then for _,v in pairs(list) do local id=type(v)=="string" and v or (type(v)=="table" and (v.id or v.symbolId)); if id then Catalog.register(id,{source="registry"}) end end end
    end
    return Catalog.list()
end

function Catalog.get(id) return Catalog._items[id] end
function Catalog.list(filter)
    local out={}; filter=filter or ""
    for _,v in pairs(Catalog._items) do local q=(v.id.." "..v.label.." "..v.category):lower(); if filter=="" or q:find(filter:lower(),1,true) then out[#out+1]=v end end
    table.sort(out,function(a,b) return a.id<b.id end); return out
end
function Catalog.categories()
    local out={}; for _,v in pairs(Catalog._items) do out[v.category]=true end; return out
end
function Catalog.noteRecent(id)
    if not Catalog._items[id] then return false end
    for i=#Catalog._recent,1,-1 do if Catalog._recent[i]==id then table.remove(Catalog._recent,i) end end
    table.insert(Catalog._recent,1,id); while #Catalog._recent>6 do table.remove(Catalog._recent) end; return true
end
function Catalog.recent() local out={}; for i,id in ipairs(Catalog._recent) do out[i]=Catalog._items[id] end; return out end
function Catalog.toggleFavorite(id) if not Catalog._items[id] then return false end; Catalog._favorites[id]=not Catalog._favorites[id]; return Catalog._favorites[id] end
function Catalog.isFavorite(id) return Catalog._favorites[id]==true end
function Catalog.setColor(id,color) if type(color)~="table" or not Catalog._items[id] then return false end; Catalog._colors[id]={r=color.r,g=color.g,b=color.b,a=color.a}; return true end
function Catalog.color(id) return Catalog._colors[id] end
function Catalog.refreshVanilla() return Catalog.refresh() end

Catalog.refresh()
return Catalog
