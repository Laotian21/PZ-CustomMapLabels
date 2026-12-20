if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Theme=require("CML_Theme")
local Store=require("CML_ThemeStore")
local Choices=require("CML_ThemeChoices")
local Options=require("CML_Options")
local Guide=require("CML_ThemeGuide")
local Controls=require("CML_ThemeControls")
local function eq(a,b,what)
    if a~=b then error(what.." expected "..tostring(b).." got "..tostring(a)) end
end
UIFont={Small=1,Medium=2}
local labels={UI_CML_Theme_obsidian="Obsidian",UI_CML_Theme_test="Named skin"}
function getText(key,a,b)
    if key=="UI_CML_Theme_UnavailableVersion" then return a.." missing "..b end
    return labels[key] or key
end
function getTextOrNull(key) return labels[key] end
local panel={}
function panel:addTitle() end
function panel:addSeparator() end
function panel:addButton() return {} end
function panel:addSlider() return {} end
function panel:addMultipleTickBox()
    local c={values={}}
    function c:addTickBox(_,v) self.values[#self.values+1]=v end
    function c:getValue(i) return self.values[i] end
    function c:setValue(i,v) self.values[i]=v end
    return c
end
function panel:addTickBox(_,_,v) return {value=v,setValue=function(self,x)self.value=x end} end
function panel:addComboBox()
    local c={values={},selected=1}
    function c:addItem(key,selected)
        self.values[#self.values+1]=getText(key)
        if selected then self.selected=#self.values end
    end
    function c:getValue() return self.selected end
    function c:setValue(v)
        self.selected=v
        if self.element then self.element.selected=v end
    end
    return c
end
PZAPI={ModOptions={create=function() return panel end}}
local def={id="test.skin",version=1,basePreset="obsidian",nameKey="UI_CML_Theme_test",
    sourceProfiles=Store.defaults().sourceProfiles,density="compact"}
def.sourceProfiles.mod.textColor="#123456"
local other={id="aaa.alt",version=2,basePreset="atlas_dark",nameKey="UI_CML_Theme_missing_key"}
local defs={def}
Theme.listPresets=function() return defs end
local persisted=Store.defaults()
persisted.custom={basePreset="obsidian",community={id=def.id,version=1},accent="#654321"}
persisted.density="comfortable"
Store.load=function() return Theme.copy(persisted) end
Store.save=function(next) persisted=Theme.copy(next);return true end
Options.init()
local combo=Options.controls.modernTheme
eq(combo.selected,5,"initial community index")
eq(combo.values[5],"Named skin","initial translation")
local box={options=Theme.copy(combo.values),selected=combo.selected,expanded=true}
function box:hidePopup() self.closed=true end
function box:clear() self.options={} end
function box:addOption(text) self.options[#self.options+1]=text end
combo.element=box
local function refresh()
    CustomMapLabels.refreshThemeChoices()
    eq(#combo.values,#box.options,"live options count")
    for i,label in ipairs(combo.values) do eq(box.options[i],label,"live option") end
end
local function apply()
    combo.selected=box.selected
    assert(panel:apply())
    return Theme.getPreferences()
end
local old=Choices.current("obsidian",persisted.custom.community)
local d=Choices.applyDefaults(old,{})
d.sourceProfiles.mod.textColor="#000000"
eq(old.sourceProfiles.mod.textColor,"#123456","draft isolated")
old.sourceProfiles.mod.textColor="#222222"
eq(def.sourceProfiles.mod.textColor,"#123456","provider isolated")
box.selected=3
defs={other,def}
refresh()
assert(box.closed and not box.expanded)
eq(combo.selected,6,"stored ID moved")
eq(box.selected,3,"pending official selection retained")
eq(combo.values[5],"aaa.alt","missing translation shows ID")
box.selected=5
defs={def}
refresh()
eq(combo.selected,5,"stored ID restored")
eq(box.selected,6,"pending missing row")
eq(box.options[6],"aaa.alt missing 2","pending unavailable label")
defs={other,def}
refresh()
eq(box.selected,5,"pending ID recovered")
box.selected=combo.selected
def.version=2
refresh()
eq(combo.selected,7,"old version separate from installed row")
eq(box.options[7],"test.skin missing 1","version placeholder")
local unchanged=apply()
eq(unchanged.custom.community.version,1,"no implicit upgrade")
eq(unchanged.custom.accent,"#654321","keep customization")
eq(unchanged.density,"comfortable","keep local density")
def.version=1
def.basePreset="stealth"
refresh()
eq(combo.selected,7,"same ID and version but wrong base")
eq(apply().modernTheme,"obsidian","preserve fallback")
def.basePreset="obsidian"
defs={}
refresh()
eq(combo.selected,5,"missing provider placeholder")
eq(apply().custom.community.id,def.id,"missing provider survives apply")
defs={def}
refresh()
eq(combo.values[5],"Named skin","provider returns")
eq(apply().density,"comfortable","return is not a user switch")
box.selected=1
eq(apply().custom,false,"same-base official clears reference")
box.selected=5
local chosen=apply()
eq(chosen.density,"compact","active choice gets density")
eq(chosen.sourceProfiles.mod.textColor,"#123456","active choice gets profiles")
eq(chosen.custom.community.version,1,"selected version")
combo.selected=1000
Options.syncThemeControls(Theme.getPreferences())
eq(combo.selected,5,"discard stale engine index")
box.selected=1
apply()
Options.controls.density:setValue(3)
box.selected=5
eq(apply().density,"comfortable","explicit density wins over recommendation")

-- Exercise the real guide selection and button callbacks with lightweight UI.
ISPanel={}
function ISPanel:derive()
    local cls={}
    function cls:new(x,y,w,h)
        return setmetatable({x=x,y=y,width=w,height=h},{__index=self})
    end
    function cls:initialise() end
    function cls:addChild() end
    function cls:setVisible() end
    function cls:bringToTop() end
    return cls
end
ISButton={}
function ISButton:new(x,y,w,h,title,target,click)
    return {width=w,initialise=function() end,setTitle=function(self,v) self.title=v end,
        setTooltip=function() end,setVisible=function() end,press=function(self) click(target,self) end}
end
Controls.viewport=function() return {contentHeight=function() end,addChild=function() end} end
local ui={width=1000,height=720,addChild=function() end,removeChild=function() end}
local guide=Guide.open(ui,false)
eq(guide.themeId,def.id,"guide starts at current provider")
eq(guide.themeButton.title,"Named skin","guide initial caption")
guide.themeButton:press()
eq(guide.themeId,"obsidian","last community cycles to first official")
eq(guide.custom,false,"same-base cycle clears community")
for i=1,4 do guide.themeButton:press() end
eq(guide.themeId,def.id,"community in cycle")
eq(guide.density,"compact","guide density recommendation")
eq(guide.sourceProfiles.mod.textColor,"#123456","guide profiles recommendation")
guide:choose("classic")
guide:choose("modern")
eq(guide.themeId,def.id,"mode toggle retains identity")
assert(guide:applyChoice())
eq(persisted.density,"compact","guide recommendation applied")
defs={}
refresh()
guide=Guide.open(ui,false)
eq(guide.themeButton.title,"test.skin missing 1","guide missing caption")
guide.themeButton:press()
eq(guide.themeId,"obsidian","missing choice cycles to official")
guide:close()
eq(Theme.getPreferences().custom.community.id,def.id,"cancel retains missing reference")
print("P5 theme choices passed")
