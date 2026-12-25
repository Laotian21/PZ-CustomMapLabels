if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

local Rows=require("CML_CanvasRows")
local ok,result=pcall(Rows.remap,{},"before","after")
assert(ok and result==nil,"empty lineStyles must remap without crashing")

local remapped=Rows.remap({
    {line=1,ink={r=1,g=0,b=0,a=1}},
    {line=2,ink={r=0,g=1,b=0,a=1}},
},"A\nB","B\nA")
assert(remapped and remapped[1].line==1 and remapped[1].ink.g==1,
    "reordered rows must keep the style attached to the matching line")
assert(remapped[2].line==2 and remapped[2].ink.r==1,
    "reordered rows must preserve both styles")

UIFont={Small="Small"}
function getTextManager()
    return {
        getFontHeight=function() return 12 end,
        MeasureStringX=function(_,_,text) return #(text or "")*8 end,
    }
end
local CanvasText=require("CML_CanvasText")
local text=CanvasText.new{
    text="A\nB",
    style={
        ink={r=1,g=0,b=0,a=1},
        lineColors={["2"]={g=1}},
        lineStyles={{line=2,ink={b=1}}},
    },
}
assert(text.inks[2] and text.inks[2].g==1 and text.inks[2].b==1,
    "legacy lineColors and lineStyles must compose on the same hard line")

local Model=require("CML_CanvasModel")
local doc=assert(Model.new("m4-compat"))
assert(Model.add(doc,{
    kind="text",x=1,y=2,text="A\nB",
    style={
        ink={r=1,g=0,b=0,a=1},
        lineColors={{r=1,g=0,b=0,a=1},{r=0,g=1,b=0,a=1}},
        lineStyles={{line=2,fontSize=24,ink={r=0,g=0,b=1,a=1}}},
    },
}))
local encoded=assert(Model.encode(doc))
local decoded=assert(Model.decode(encoded))
local style=decoded.items[1].style
assert(style.lineColors and style.lineColors[2].g==1,
    "model round trip must retain legacy lineColors")
assert(style.lineStyles and style.lineStyles[1].line==2 and style.lineStyles[1].fontSize==24,
    "model round trip must retain lineStyles")

local function box(value,initial)
    return {initial=initial or value,getInternalText=function(self) return value end}
end
local legacy={
    text="A\nB",
    style={ink={r=.2,g=.3,b=.4,a=.5},lineColors={
        {r=.9,g=.1,b=.2,a=.37},{r=.1,g=.8,b=.3,a=.63},
    }},
}
legacy.style.lineStyles={{line=1,bold=false}}
local w={
    original=legacy,rowOpen=true,rowIndex=2,
    boxes={
        rowInk=box("#112233","#112233"),
        rowSize=box("",""),rowFont=box("RowInherit","RowInherit"),
        rowBold=box("RowInherit","RowInherit"),
    },
    choices={rowFont="RowInherit",rowBold="RowInherit"},
    initial={rowFont="RowInherit",rowBold="RowInherit"},
}
local migratedStyle={lineColors=legacy.style.lineColors}
assert(Rows.apply(w,legacy,migratedStyle,nil,nil,function(value,fallback)
    if type(value)=="table" then
        return {r=value.r or fallback.r,g=value.g or fallback.g,b=value.b or fallback.b,a=value.a or fallback.a}
    end
end))
assert(migratedStyle.lineColors==legacy.style.lineColors and #migratedStyle.lineStyles==1 and migratedStyle.lineStyles[1].bold==false,
    "opening a legacy object without an edit must preserve compatibility data")
w.boxes.rowSize.initial=""
w.boxes.rowSize.getInternalText=function() return "24" end
local editedStyle={lineColors=legacy.style.lineColors}
assert(Rows.apply(w,legacy,editedStyle,nil,nil,function(value,fallback)
    if type(value)=="table" then
        return {r=value.r or fallback.r,g=value.g or fallback.g,b=value.b or fallback.b,a=value.a or fallback.a}
    end
end))
assert(editedStyle.lineStyles and editedStyle.lineStyles[1].ink.a==.37
    and editedStyle.lineStyles[2].ink.a==.63,
    "valid row edits must migrate legacy RGBA colors without quantizing alpha")
assert(editedStyle.lineStyles[1].bold==false and editedStyle.lineStyles[2].bold==nil,
    "legacy row color migration must retain explicit bold=false")
assert(not editedStyle.lineColors,"successful migration must clear legacy lineColors")

print("M4 line style compatibility PASS")
