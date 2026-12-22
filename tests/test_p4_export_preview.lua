if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local real=require
local api,sym={}
function isClient() return false end
local function make(text,x,y,shared)
    local s={text=text,x=x,y=y,shared=shared==true}
    s.isText=function() return true end;s.isTexture=function() return false end
    s.isUserDefined=function() return true end;s.isShared=function() return s.shared end
    s.isAuthorLocalPlayer=function() return true end;s.canClientModify=function() return true end
    s.getUntranslatedText=function() return nil end;s.getTranslatedText=function() return s.text end
    s.getWorldX=function() return s.x end;s.getWorldY=function() return s.y end
    s.getScale=function() return 1 end;s.getRotation=function() return 0 end
    s.getAnchorX=function() return .5 end;s.getAnchorY=function() return .5 end
    s.isMatchPerspective=function() return false end;s.isApplyZoom=function() return true end
    s.getMinZoom=function() return 0 end;s.getMaxZoom=function() return 24 end
    s.getRed=function() return .2 end;s.getGreen=function() return .3 end;s.getBlue=function() return .4 end;s.getAlpha=function() return 1 end
    s.isMatchPerspective=function() return false end;s.isApplyZoom=function() return true end;s.getLayerID=function() return "text-note" end
    return s
end
local first=make("Original",10,20);api[1]=first
local fake={getSymbolCount=function() return #api end,getSymbolByIndex=function(_,i) return api[i+1] end}
function require(k)
    if k=="CML_Engine" then return {_resolveMapSymbolsAPI=function() return fake end} end
    if k=="CML_NoteBridge" then return {sameCohort=function(a,b) return a and b and #a==#b and a[1].sym==b[1].sym and a[1].stamp==b[1].stamp end,readNative=function(_,s) return {key="k",stamp="s",snapshot={x=s.x,y=s.y}} end} end
    if k=="CML_CanvasStore" then return {isCurrent=function(session) return session and session.valid==true end} end
    return real(k)
end
local Preview=require("CML_ExportPreview")
local doc={format="CML_CANVAS_V4",version=4,boardId="b",revision=7,layers={{id="default",visible=true,locked=false}},items={
    {id="draft",kind="text",layerId="default",x=10,y=20,text="Draft\ntext",generation=1,revision=1,style={fontSize=16,ink="#112233",shadow={strength=.2,color={r=0,g=0,b=0,a=1}}}},
    {id="copy",kind="text",layerId="default",x=50,y=60,text="Copy",generation=1,revision=1},
}}
local Model=require("CML_CanvasModel");assert(Model.validate(doc))
local source={kind="native",key="k",stamp="s",private=true,confirmed=true}
local links={draft={kind="native",key="k",stamp="s",generation=1,private=true,confirmed=true}}
local white=assert(Preview.simplify({kind="text",text="White",x=1,y=2}))
assert(white.r==1 and white.g==1 and white.b==1 and white.a==1)
assert(white.anchorX==0 and white.anchorY==0)
local icon=assert(Preview.simplify({kind="icon",symbolId="Star",x=1,y=2}))
assert(icon.anchorX==.5 and icon.anchorY==.5)
local reset=assert(Preview.simplify({kind="text",text="Reset",x=10,y=12},
    {layerID="text-street",rotation=23,anchorX=.4,anchorY=.8,matchPerspective=true,minZoom=12,maxZoom=17}))
assert(reset.layerID=="text-street" and reset.rotation==0 and not reset.matchPerspective
    and reset.anchorX==0 and reset.anchorY==0 and reset.minZoom==0 and reset.maxZoom==24)
local tone=assert(Preview.simplify({kind="text",text="Tint",x=1,y=2,style={ink={.1,.2,.4},color={a=.3},alpha=.8}}))
assert(tone.r==.1 and tone.g==.2 and tone.b==.4 and tone.a==.3)
local native={kind="text",text="Original",x=10,y=20,r=.2,g=.3,b=.4,a=1,scale=1,rotation=0,anchorX=.5,anchorY=.5,
    matchPerspective=false,applyZoom=true,minZoom=0,maxZoom=24,layerID="text-note"}
local r=assert(Preview.make({mode="guide",symbols={{id="native",snapshot=native,source=source}},canvas={doc=doc,linksById=links}}))
assert(r.merged==1 and r.guideEligible and r.oneSided==0 and #r.standardItems==0 and #r.originalIndices==0)
assert(r.differences[1]==nil)
local guideRemainder=assert(Preview.make({mode="guide",symbols={
    {id="native",snapshot=native,source=source},
    {id="unmatched",snapshot={kind="text",text="Elsewhere",x=80,y=90,r=.8,g=.7,b=.6,a=1,scale=1,
        rotation=0,anchorX=.5,anchorY=.5,matchPerspective=false,applyZoom=true,minZoom=0,maxZoom=24}},
},canvas={doc=doc,linksById=links}}))
assert(#guideRemainder.standardItems==1 and guideRemainder.standardItems[1].id=="unmatched"
    and guideRemainder.originalIndices[1]==2)
local standardMode=assert(Preview.make({mode="standard",symbols={
    {id="native",snapshot=native,source=source},
    {id="unmatched",snapshot={kind="text",text="Elsewhere",x=80,y=90,r=.8,g=.7,b=.6,a=1,scale=1,
        rotation=0,anchorX=.5,anchorY=.5,matchPerspective=false,applyZoom=true,minZoom=0,maxZoom=24}},
},canvas={doc=doc,linksById=links}}))
assert(#standardMode.standardItems==2 and standardMode.originalIndices[1]==1 and standardMode.originalIndices[2]==2)
local s=assert(Preview.make({mode="simplify",symbols={},canvas={doc=doc,linksById={}}}))
local textLoss=false
for _,loss in ipairs(s.differences[1].losses) do if loss.field=="text" then textLoss=true end end
assert(#s.standardItems==2 and #s.originalIndices==2 and s.originalIndices[1]==false and s.originalIndices[2]==false
    and #s.differences==2 and textLoss)
local replacement=assert(Preview.make({mode="simplify",symbols={{id="native",snapshot=native,source=source}},canvas={doc=doc,linksById=links}}))
assert(replacement.merged==1 and #replacement.standardItems==2 and replacement.standardItems[1].text=="Draft text"
    and replacement.standardItems[2].text=="Copy" and replacement.originalIndices[1]==false
    and replacement.originalIndices[2]==false)
local long=Model.clone(doc);long.items[1].text=string.rep("x",513)
assert(not Preview.make({mode="simplify",symbols={},canvas={doc=long,linksById={}}}))
local selected={{id="native",wrapper=first,snapshot=native}}
local state={controller={doc=doc},session={doc=doc,valid=true,links={draft={kind="native",key="old",stamp="old",generation=1}}}}
local ui={_cmlCanvasRuntime=state}
state.session.valid=false
local stale,staleWhy=Preview.confirmed(ui,selected,doc)
assert(not stale and staleWhy=="canvas_changed")
state.session.valid=true
local confirmed,rev=Preview.confirmed(ui,selected,doc)
assert(confirmed and rev==7 and selected[1].source and selected[1].source.private)
local clean=assert(Preview.make({mode="guide",symbols=selected,canvas={doc=doc,linksById=confirmed}}))
assert(Preview.matches(clean.stable,{mode="guide",symbols=selected,canvas={doc=doc,linksById=confirmed}}))
assert(not Preview.matches(clean.stable,{mode="board",symbols=selected,canvas={doc=doc,linksById=confirmed}}))
assert(clean.merged==0 and #clean.standardItems==1)
state.session.links.draft={kind="native",key="k",stamp="s",generation=1}
local ref={api=fake,sym=first,cohort={{sym=first,stamp="s"}}}
state.session.nativeRefs={[state.session.links.draft]=ref}
local verified=assert(Preview.confirmed(ui,selected,doc))
assert(verified.draft and Preview.make({mode="guide",symbols=selected,canvas={doc=doc,linksById=verified}}).merged==1)
api[2]=make("Neighbour",10,20)
assert(not Preview.confirmed(ui,selected,doc).draft)
api[2]=nil;state.session.nativeRefs=nil
assert(not Preview.confirmed(ui,selected,doc).draft)
local encoded=assert(require("CML_Json").encode(clean))
assert(not encoded:find('"key"',1,true) and not encoded:find('"stamp"',1,true) and not encoded:find('"wrapper"',1,true))
print("P4 export preview decision, simplify, ambiguity and confirmation passed")
