if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

UIFont={Small="Small"}
function getTextManager()
    return {
        getFontHeight=function() return 12 end,
        MeasureStringX=function(_,_,text) return #(text or "")*8 end,
    }
end

local Rows=require("CML_CanvasRows")
local parse=require("CML_Style").parseRGB
local function box(value,initial)
    return {initial=initial==nil and value or initial,getInternalText=function(self) return value end}
end
local function rowWindow(item,index)
    return {
        original=item,rowBase=item,rowOpen=true,rowIndex=index,
        boxes={
            rowInk=box("#112233"),rowSize=box("24",""),
            rowFont=box("RowInherit"),rowBold=box("RowInherit"),
        },
        choices={rowFont="RowInherit",rowBold="RowInherit"},
        initial={rowFont="RowInherit",rowBold="RowInherit"},
    }
end

-- <br> creates two display fragments from one hard line. Equal legacy
-- fragment colors can migrate to one hard-line style without loss.
local item={text="A<br>B\nC",style={
    ink={r=.2,g=.3,b=.4,a=.5},
    lineColors={{r=1,g=0,b=0,a=.37},{r=1,g=0,b=0,a=.37},{r=0,g=1,b=0,a=.63}},
}}
local style={lineColors=item.style.lineColors}
assert(Rows.apply(rowWindow(item,2),item,style,nil,nil,parse))
assert(not style.lineColors and style.lineStyles and #style.lineStyles==2,
    "equal display-fragment colors must migrate to hard-line styles")
assert(style.lineStyles[1].line==1 and style.lineStyles[1].ink.r==1
    and style.lineStyles[1].ink.a==.37 and style.lineStyles[1].bold==nil,
    "first hard line must retain exact migrated RGBA without adding a bold override")
assert(style.lineStyles[2].line==2 and style.lineStyles[2].ink.g==1
    and style.lineStyles[2].ink.a==.63,
    "second hard line must retain exact migrated RGBA")

-- Mixed colors inside one hard line cannot be represented by lineStyles.
local mixed={text="A<br>B\nC",style={
    ink={r=.2,g=.3,b=.4,a=.5},
    lineColors={{r=1,g=0,b=0,a=1},{r=0,g=0,b=1,a=1},{r=0,g=1,b=0,a=1}},
}}
local mixedStyle={lineColors=mixed.style.lineColors}
assert(Rows.apply(rowWindow(mixed,2),mixed,mixedStyle,nil,nil,parse))
assert(mixedStyle.lineColors and mixedStyle.lineStyles,
    "mixed display colors must stay on compatibility path beside new row styles")

-- Existing manual rows keep their non-color properties while legacy color
-- becomes the effective row ink.
local combined={text="A\nB",style={
    ink={r=1,g=1,b=1,a=1},
    lineColors={{r=1,g=0,b=0,a=1},{r=0,g=1,b=0,a=1}},
    lineStyles={{line=2,fontSize=24}},
}}
local combinedStyle={lineColors=combined.style.lineColors,lineStyles=combined.style.lineStyles}
assert(Rows.apply(rowWindow(combined,1),combined,combinedStyle,nil,nil,parse))
assert(not combinedStyle.lineColors and combinedStyle.lineStyles[1].line==1
    and combinedStyle.lineStyles[1].ink.r==1
    and combinedStyle.lineStyles[2].fontSize==24
    and combinedStyle.lineStyles[2].ink.g==1,
    "legacy colors must merge with existing row attributes")

-- Text edits still align old display-fragment colors before any row edit.
local moved={text="A\nB",style={
    ink={r=1,g=1,b=1,a=1},
    lineColors={{r=1,g=0,b=0,a=1},{r=0,g=1,b=0,a=1}},
}}
local movedStyle={lineColors=moved.style.lineColors}
local movedItem={text="B\nA\nC",style=moved.style}
local w={original=moved,rowBase=moved,rowOpen=false}
assert(Rows.apply(w,movedItem,movedStyle,nil,nil,parse))
assert(not movedStyle.lineColors and movedStyle.lineStyles[1].ink.g==1
    and movedStyle.lineStyles[2].ink.r==1,
    "reordered hard lines must carry legacy colors with their text")


local M=require("CML_CanvasModel")
local J=require("CML_Json")
local T=require("CML_CanvasText")
local base={r=.28,g=.3,b=.4,a=.2}
local red={r=.91234,g=.02,b=.1,a=.37123}
local green={r=.15,g=.77,b=.04,a=0}
local blue={r=.11,g=.24,b=.97,a=.61}
local function edited(before,text,order,clear)
    local snapshot=J.encode(before)
    local out=M.clone(before)
    out.text=text or before.text
    local win={original=before,rowOrder=order,rowIndex=clear,rowOpen=clear~=nil,boxes={},choices={},initial={}}
    if clear then win.boxes.rowInk=box("","#112233") end
    assert(Rows.apply(win,out,out.style,nil,nil,parse))
    assert(J.encode(before)==snapshot,"row edits must not alter undo snapshots")
    return out
end
local function check(out,expected)
    local widget=T.new(out)
    for i,v in ipairs(expected) do
        local ink=widget.inks and widget.inks[i] or widget.style.ink
        assert(ink.r==v.r and ink.g==v.g and ink.b==v.b and ink.a==v.a,"unexpected fragment "..i)
    end
end
local before={text="One\nOne\nTwo",style={ink=base,lineColors={red,green,blue},
    lineStyles={{line=1,bold=false},{line=2,fontId="native"},{line=3,ink="#FF0000"}}}}
local swapped=edited(before,nil,{2,1,3})
local override={r=1,g=0,b=0,a=blue.a}
check(swapped,{green,red,override})
assert(swapped.style.lineStyles[1].fontId=="native" and swapped.style.lineStyles[2].bold==false)
local cleared=edited(swapped,nil,nil,2)
assert(cleared.style.lineStyles[2].bold==false and not cleared.style.lineStyles[2].ink)
cleared.style.ink=blue
check(cleared,{green,blue,override})
local legacy={text="A<br>B\nC\nC",style={ink=base,lineColors={red,green,blue,red},
    layout="list",titleInk="#FFFFFF",lineStyles={{line=2,bold=false}}}}
local title={r=1,g=1,b=1,a=red.a}
local swappedLegacy=edited(legacy,nil,{1,3,2})
check(swappedLegacy,{title,green,red,blue})
assert(swappedLegacy.style.lineStyles[1].line==3)
local added=edited(swappedLegacy,"A<br>B\nD\nC\nC",{1,0,2,3})
check(added,{title,green,base,red,blue})
local removed=edited(added,legacy.text,{1,3,4})
check(removed,{title,green,red,blue})
local middle=edited(removed,nil,nil,2)
middle.style.ink=green
check(middle,{title,green,green,blue})
assert(#middle.style.lineColors==2 and middle.style.lineStyles[1].line==3)
local reset=edited(removed,nil,nil,3)
reset.style.ink=green
check(reset,{title,green,red,green})
for _,mode in ipairs({"columns","vertical"}) do
    local st={lineColors={red,green},layout=mode,wrapWidth=1}
    assert(Rows.migrate(st,"Very long words\nAB"))
    assert(#st.lineStyles==2 and st.lineStyles[2].ink.a==0)
end
for _,st in ipairs({
    {lineColors={red}},{lineColors={red,green}},{lineColors={[2]=red}},
    {lineColors={red,red,blue},layout="list",titleInk="#FFFFFF"},
}) do
    local oldColors=st.lineColors
    assert(not Rows.migrate(st,"A<LINE>B\nC") and st.lineColors==oldColors and not st.lineStyles)
end
local colors={}
for i=1,256 do colors[i]=red end
local many=string.rep("A\n",255).."B"
local full={lineColors=colors,lineStyles={{line=257,bold=false}}}
assert(not Rows.migrate(full,many) and full.lineColors==colors and full.lineStyles[1].line==257)
full.lineStyles[1].line=256
assert(Rows.migrate(full,many) and #full.lineStyles==256 and full.lineStyles[256].bold==false)
local over={text=many,style={lineColors=colors}}
local extended=edited(over,"added\n"..many)
assert(#extended.style.lineStyles==256 and extended.style.lineStyles[256].line==257)
-- Changing only the break syntax must not drop or reassign fragment colors.
local split={text="A<br>B\nC",style={ink=base,lineColors={red,green,blue}}}
local hard=edited(split,"A\nB\nC")
check(hard,{red,green,blue})
assert(not hard.style.lineColors and #hard.style.lineStyles==3)
local joined=edited({text="A\nB\nC",style=split.style},"A<LINE>B\nC")
check(joined,{red,green,blue})
assert(joined.style.lineColors and not joined.style.lineStyles)
local mixedRow={text=split.text,style={ink=base,lineColors={red,green,blue},
    lineStyles={{line=1,bold=false,fontSize=17}}}}
local function clearPicker(src)
    local win=rowWindow(src,1)
    win.boxes.rowInk=box("")
    local out=M.clone(src)
    local edit={rowInk="",clearRowInk=true}
    assert(Rows.apply(win,out,out.style,edit,edit,parse))
    return out,win
end
local resetMixed,win=clearPicker(mixedRow)
check(resetMixed,{base,base,blue})
assert(not win.rowInkLimited and resetMixed.style.lineStyles[1].bold==false
    and resetMixed.style.lineStyles[1].fontSize==17 and not resetMixed.style.lineStyles[1].ink)
local gap,gapWindow=clearPicker({text="A\nB<br>C",style={ink=base,lineColors={red,green,blue}}})
check(gap,{base,green,blue})
assert(gapWindow.rowInkLimited and #gap.style.lineColors==3)
local onlyCase={text="A",style={ink=base,lineColors={"#FF0000"}}}
local noChange=rowWindow(onlyCase,1)
noChange.rowBase=nil
noChange.boxes.rowInk=box(" ff0000 ","#FF0000")
local untouched=M.clone(onlyCase.style)
local valid,changed=Rows.apply(noChange,onlyCase,untouched,nil,{rowInk=true},parse)
assert(valid and not changed and not untouched.lineStyles and untouched.lineColors[1]=="#FF0000")
print("M4 row migration PASS")
