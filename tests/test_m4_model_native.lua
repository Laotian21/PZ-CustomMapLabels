if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

local Model=require("CML_CanvasModel")

local Json=require("CML_Json")
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Theme=require("CML_Theme")
local doc=assert(Model.new("m4-native"))
local function add(style)
    return Model.add(doc,{kind="text",x=1,y=2,text="Native",style=style})
end
assert(add({ink="#12ABCD"}) and add({fontId="@follow",fontVersion=1}))
assert(not add({fontId="native"}) and not add({fontId="@follow",fontVersion=2}))
assert(not add({lineStyles={{line=1,fontId="@follow",fontVersion=1}}}))
assert(Theme.setPreset("classic_vanilla"))
local decoded=assert(Model.decode(assert(Model.encode(doc))))
assert(decoded.version==5 and decoded.format==Model.FORMAT_V5 and not decoded.items[2].style.fontId and not decoded.items[2].style.fontVersion)
assert(Theme.setPreferences({uiMode="modern",canvasFont="rice"}))
local out,report=assert(Export.makeDocument(doc,{kind="full"}))
assert(not out.items[1].style.fontId and out.items[2].style.fontId=="rice")
assert(Theme.setPreferences({canvasFont="ink"}))
assert(Share.decode(Share.encode(out,report.source)).doc.items[2].style.fontId=="rice")
assert(not Share.copyInto(Model.new("dst"),{doc=doc}))
local dst,receipt=assert(Share.copyInto(Model.new("dst"),{doc=out,source=report.source}))
local nextDoc,nextReport=assert(Export.makeDocument(doc,{kind="full"}))
local merged,_,info=assert(Share.mergeInto(dst,{doc=nextDoc,source=nextReport.source},receipt))
assert(info.conflicts==1 and info.unchanged==1 and info.details[2].reason=="font changed")
assert(merged.items[2].style.fontId=="rice" and nextDoc.items[2].style.fontId=="ink")
local raw=assert(Share.encode(doc))
local envelope=assert(Json.decode(raw))
assert(envelope.canvas.items[2].style.fontId=="ink" and doc.items[2].style.fontId=="@follow")
envelope.canvas.items[2].style.fontId="@follow"
assert(not Model.validateWire(envelope.canvas) and not Model.decode(Json.encode(envelope.canvas)))
assert(not Share.decode(Json.encode(envelope)))
-- Older portable unknown faces are never mistaken for local metadata.
envelope.canvas.items[2].style.fontId="cml_follow"
assert(Share.decode(Json.encode(envelope)).doc.items[2].style.fontId=="cml_follow")
print("M4 native font model validation PASS")
