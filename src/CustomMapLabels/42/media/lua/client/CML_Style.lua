-- Shared numeric/color editor. A gesture has one pending patch, committed
-- only on release. Source rows and their identity fields are never modified.
local Style={}
Style.__index=Style
Style.groups={Color={"r","g","b"},Alpha={"a"},Scale={"scale"},Angle={"rotation"},
    Anchor={"anchorX","anchorY"},Range={"minZoom","maxZoom"}}
Style.defaults={r=0,g=0,b=0,a=1,scale=1,rotation=0,anchorX=0.5,anchorY=0.5,minZoom=0,maxZoom=24}
local unit={0,1}
local coord={-1000000,1000000}
local zoom={0,24}
local limits={r=unit,g=unit,b=unit,a=unit,anchorX=unit,anchorY=unit,
    scale={0,50},rotation={-360,360},minZoom=zoom,maxZoom=zoom,x=coord,y=coord}

function Style.any(t)
    for _ in pairs(t) do return true end
    return false
end

function Style.new(symbols)
    if not symbols or #symbols==0 then return nil end
    return setmetatable({base=symbols,changes={},history={},selection={1},focus=1},Style)
end

function Style:select(indices)
    if #indices==0 then return false end
    local seen={}
    for _,i in ipairs(indices) do
        if not self.base[i] or seen[i] then return false end
        seen[i]=true
    end
    self.selection,self.focus,self.pending=indices,indices[1],nil
    return true
end

function Style:value(i,k)
    return (self.changes[i] and self.changes[i][k]) or self.base[i][k]
end

function Style:mixed(group)
    for _,k in ipairs(Style.groups[group]) do
        local v=self:value(self.focus,k)
        for _,i in ipairs(self.selection) do if self:value(i,k)~=v then return true end end
    end
    return false
end

function Style:sample(i,groups)
    local p={}
    local src=i and self.base[i]
    for group,on in pairs(groups) do
        if on then
            for _,k in ipairs(Style.groups[group]) do
                p[k]=src and self:value(i,k) or Style.defaults[k]
            end
        end
    end
    return p
end

function Style:current()
    local result={}
    for k,v in pairs(self.base[self.focus]) do result[k]=v end
    for k,v in pairs(self.changes[self.focus] or {}) do result[k]=v end
    for k,v in pairs(self.pending or {}) do result[k]=v end
    return result
end

function Style:stage(patch)
    self.pending=nil
    if not Style.any(patch) then return false end
    for k,v in pairs(patch) do
        local range=limits[k]
        if not range or type(v)~="number" or v~=v or v<range[1] or v>range[2]
            or (k=="scale" and v==0) then return false end
    end
    if (patch.x or patch.y) and #self.selection~=1 then return false end
    if patch.minZoom or patch.maxZoom then
        for _,i in ipairs(self.selection) do
            if (patch.minZoom or self:value(i,"minZoom"))>(patch.maxZoom or self:value(i,"maxZoom")) then
                return false
            end
        end
    end
    self.pending=patch
    return true
end

function Style:commit(patch)
    if patch and not self:stage(patch) then return false end
    if not self.pending then return false end
    local previous={}
    for _,i in ipairs(self.selection) do
        local old=self.changes[i]
        local updated={}
        for k,v in pairs(old or {}) do updated[k]=v end
        local changed=false
        for k,v in pairs(self.pending) do
            if v~=self:value(i,k) then
                changed=true
                if v==self.base[i][k] then updated[k]=nil else updated[k]=v end
            end
        end
        if changed then
            previous[i]=old or false
            self.changes[i]=Style.any(updated) and updated or nil
        end
    end
    self.pending=nil
    if Style.any(previous) then
        if #self.history>=32 then table.remove(self.history,1) end
        self.history[#self.history+1]=previous
    end
    return true
end

function Style:undo()
    self.pending=nil
    if #self.history==0 then return false end
    for i,old in pairs(table.remove(self.history)) do self.changes[i]=old or nil end
    return true
end

function Style.hex(s)
    return string.format("#%02X%02X%02X",math.floor(s.r*255+0.5),math.floor(s.g*255+0.5),math.floor(s.b*255+0.5))
end

function Style.parseRGB(text)
    local hex=text:match("^%s*#?([0-9a-fA-F]+)%s*$")
    if hex and #hex==6 then
        return {r=tonumber(hex:sub(1,2),16)/255,g=tonumber(hex:sub(3,4),16)/255,b=tonumber(hex:sub(5,6),16)/255}
    end
    local r,g,b=text:match("^%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*$")
    if r and tonumber(r)<=255 and tonumber(g)<=255 and tonumber(b)<=255 then
        return {r=tonumber(r)/255,g=tonumber(g)/255,b=tonumber(b)/255}
    end
end

-- Use the vanilla picker colour space and textures without installing its
-- focus, close-on-accept or window dragging handlers.
function Style.hsb(s)
    if ISColorPickerHSB and ISColorPickerHSB.toHSB then
        return ISColorPickerHSB:toHSB({getR=function() return s.r end,
            getG=function() return s.g end,getB=function() return s.b end})
    end
    local v=math.max(s.r,s.g,s.b)
    local d=v-math.min(s.r,s.g,s.b)
    if d==0 then return 0,0,v end
    local h
    if v==s.r then h=(s.g-s.b)/d elseif v==s.g then h=2+(s.b-s.r)/d else h=4+(s.r-s.g)/d end
    return (h/6+1)%1,d/v,v
end

function Style.rgb(h,s,b)
    local function channel(n)
        local k=(n+h*6)%6
        return b*(1-s*math.max(0,math.min(k,4-k,1)))
    end
    return {r=channel(5),g=channel(3),b=channel(1)}
end

return Style
