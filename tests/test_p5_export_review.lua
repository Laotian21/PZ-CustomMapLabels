if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

local Review=require("CML_ExportReview")
local function eq(actual,expected,message)
    assert(actual==expected,(message or "").." expected "..tostring(expected).." got "..tostring(actual))
end
local function has(text,needle,message)
    assert(text:find(needle,1,true),message or ("missing "..needle))
end

UIFont={Small=0}
local fontHeight=26
local measureCalls=0
local manager={}
function manager:getFontHeight() return fontHeight end
function manager:MeasureStringX(_,text)
    measureCalls=measureCalls+1
    return #text*13
end
function getTextManager() return manager end

local translations={
    UI_CML_ExportReview_Heading="Standard pack export preview",
    UI_CML_ExportReview_Count="Item %1/%2",
    UI_CML_ExportReview_Title="Export %1/%2",
    UI_CML_ExportReview_Page="Page %1/%2",
    UI_CML_ExportReview_Item="Item %1 / %2: %3",
    UI_CML_ExportReview_Skipped="Skipped items: %1",
    UI_CML_ExportReview_Original="Original",
    UI_CML_ExportReview_Simplified="Result",
    UI_CML_ExportReview_None="None",
    UI_CML_ExportReview_EmptyValue="Empty",
    UI_CML_ExportReview_Text="Text",
    UI_CML_ExportReview_Graphic="Graphic",
    UI_CML_ExportReview_Layer="Layer",
    UI_CML_ExportReview_True="Yes",
    UI_CML_ExportReview_False="No",
    UI_CML_ExportReview_ReasonWhitespace="Whitespace normalized",
    UI_CML_ExportReview_ReasonNote="Note converted to text",
    UI_CML_ExportReview_ReasonStyle="Unsupported style",
    UI_CML_ExportReview_ReasonEstimatedScale="Estimated scale",
    UI_CML_ExportReview_ReasonEstimatedIconScale="Icon size converted to scale",
    UI_CML_ExportReview_FieldText="Text field",
    UI_CML_ExportReview_FieldScale="Size / scale",
    UI_CML_ExportReview_FieldShadow="Shadow",
    UI_CML_ExportReview_FieldColor="Color",
    UI_CML_ExportReview_FieldStrength="Strength",
    UI_CML_ExportReview_FieldLeader="Leader",
    UI_CML_ExportReview_FieldNumbered="Numbering",
    UI_CML_ExportReview_FieldLayer="Layer",
    UI_CML_ExportReview_FieldPosition="Position",
    UI_CML_ExportReview_FieldDirection="Direction",
    UI_CML_ExportReview_FieldAnchor="Anchor",
    UI_CML_ExportReview_FieldZoom="Apply zoom",
    UI_CML_ExportReview_FieldMinZoom="Min zoom",
    UI_CML_ExportReview_FieldMaxZoom="Max zoom",
    UI_CML_ExportReview_FieldPerspective="Perspective",
    UI_CML_ExportReview_Omitted="Dropped %1 (%2), original %3",
    UI_CML_ExportReview_Draft="Canvas draft",
    UI_CML_ExportReview_Loss="Loss: %1 (%2), original %3, result %4",
    UI_CML_ExportReview_Empty="No simplifications to review",
    UI_CML_ExportReview_PreviousItem="Previous item",
    UI_CML_ExportReview_NextItem="Next item",
    UI_CML_ExportReview_PreviousPage="Previous page",
    UI_CML_ExportReview_NextPage="Next page",
    UI_CML_ExportReview_Confirm="Accept",
    UI_CML_ExportReview_Close="Cancel",
}
function getText(key,...)
    local value=translations[key] or ("Localized "..key:gsub("UI_CML_ExportReview_",""))
    local arguments={...}
    for index,argument in ipairs(arguments) do
        value=value:gsub("%%"..index,tostring(argument))
    end
    return value
end

ISPanel={}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={},drawn={}}, {__index=ISPanel})
end
function ISPanel:initialise() end
function ISPanel:addChild(child) self.children[#self.children+1]=child end
function ISPanel:setVisible(value) self.visible=value end
function ISPanel:drawText(value,_,y)
    self.drawn[#self.drawn+1]=value
    self.drawnY=self.drawnY or {}
    self.drawnY[#self.drawnY+1]=y
end
function ISPanel:drawRect(...) self.lastRect={...} end
function ISPanel:drawRectBorder(...) self.lastBorder={...} end
function ISPanel.prerender() end
function ISPanel:removeChild(child)
    for i,value in ipairs(self.children) do
        if value==child then table.remove(self.children,i);return end
    end
end

ISButton={}
function ISButton:new(x,y,w,h,title,target,callback)
    return setmetatable({x=x,y=y,width=w,height=h,title=title,target=target,callback=callback,enabled=true},
        {__index=ISButton})
end
function ISButton:initialise() end
function ISButton:setEnable(value) self.enabled=value end
function ISButton:setTitle(value) self.title=value end
function ISButton:click()
    if self.enabled then return self.callback(self.target,self) end
end

local function makeOwner(width,height)
    local owner={width=width,height=height,children={}}
    function owner:addChild(child) self.children[#self.children+1]=child end
    function owner:removeChild(child)
        for i,value in ipairs(self.children) do
            if value==child then table.remove(self.children,i);return end
        end
    end
    return owner
end

local function render(p)
    p:prerender()
    p.card.drawn,p.card.drawnY={},{}
    p.card:prerender()
    p.drawn,p.drawnY=p.card.drawn,p.card.drawnY
end
local owner=makeOwner(330,265)
local longText=string.rep("Long label test text ",24).."END MARKER"
local result={
    skipped=3,
    differences={
        {
            itemId="draft-one",
            original={kind="text",text="Original content",x=10,y=20,r=.2,g=.3,b=.4,a=1,scale=1,rotation=0,layerID="text-note"},
            new={kind="text",text=longText,x=30,y=40,r=.8,g=.7,b=.6,a=1,scale=1.5,rotation=90,layerID="text-note"},
            losses={
                {field="text",reason="whitespace_normalized",original="Before\nAfter",new="Before After"},
                {field="leader",reason="leader_not_supported",original="arrow",new=nil},
                {field="shadow",reason="canvas_style_not_in_standard",
                    original={strength=.5,color={r=.2,g=.3,b=.4,a=1}},new=nil},
                {field="scale",reason="estimated_icon_scale",original=24,new=1.5},
            },
        },
        {
            itemId="new-marker",
            original=nil,
            new={kind="texture",symbolId="new.graphic",x=6,y=9,r=.1,g=.2,b=.3,a=1,scale=2,rotation=30},
            losses={{field="kind",reason="note_as_standard_text",original="note",new="text"},
                {field="numbered",reason="numbering_not_supported",original=true,new=nil}},
        },
    },
}

local accepted=0
eq(Review.open(owner,result,function() accepted=accepted+1 end),true,"review opens")
local panel=owner._cmlExportReviewState.panel
eq(panel.width,owner.width,"full-size overlay catches clicks across owner")
eq(panel.height,owner.height,"full-size overlay covers owner height")
assert(panel.onMouseDown() and panel.onRightMouseUp() and panel.onMouseWheel(),"overlay swallows pointer input")
assert(panel.cardWidth<=owner.width and panel.cardHeight<=owner.height,"review card fits owner")
render(panel)
eq(panel.lastRect[5],1,"underlying text cannot bleed into the review")
has(panel.drawn[1],"Page ","page indicator rendered in frame title")
assert(panel.card.closeButton and panel.card._cmlFrame.spec.placement=="anchored")
assert(panel.confirm.y>panel.nextPage.y+panel.nextPage.height+3,"confirmation has its own footer")

local callsAfterFirst=measureCalls
for _=1,8 do panel.drawn={};render(panel) end
eq(measureCalls,callsAfterFirst,"steady-state rendering does not remeasure layout")

local pages={}
local bodyParts={}
local pageCount=0
repeat
    panel.drawn={}
    panel.drawnY={}
    render(panel)
    pageCount=pageCount+1
    pages[#pages+1]=table.concat(panel.drawn,"\n")
    for lineIndex=2,#panel.drawn do bodyParts[#bodyParts+1]=panel.drawn[lineIndex] end
    assert(pageCount<100,"pagination terminates")
until not Review.stepPage(owner,1)
local allPages=table.concat(bodyParts,"\n")
local flattened=allPages:gsub("\n","")
has(flattened,"Original content","original text is displayed")
has(flattened,"Skipped items: 3","skipped count is translated and formatted")
has(flattened,"Original","original label is translated")
has(flattened,"Result","simplified label is translated")
assert(not allPages:find("UI_CML_",1,true),"review labels are translated")
assert(not allPages:find("table: 0x",1,true),"nested values never expose table addresses")
assert(not allPages:find("\\n",1,true),"physical breaks must not turn into escape sequences")
has(allPages,"\nAfter","loss details retain a physical line break")
has(flattened,"END MARKER","complete long text remains accessible across pages")
has(flattened,"Unsupported style","loss reason is localized")
has(flattened,"Icon size converted to scale","icon scale loss reason is localized")
has(flattened,"Shadow","nested style field is localized")
has(flattened,"Strength","nested numeric field is localized")

eq(Review.step(owner,1),true,"next item changes focus")
eq(owner._cmlExportReviewState.index,2,"next item updates index")
local newItemParts={}
repeat
    panel.drawn={}
    panel.drawnY={}
    render(panel)
    for lineIndex=2,#panel.drawn do newItemParts[#newItemParts+1]=panel.drawn[lineIndex] end
until not Review.stepPage(owner,1)
local newItemText=table.concat(newItemParts,"\n"):gsub("\n","")
has(newItemText,"new.graphic","new graphic identifier is shown")
has(newItemText,"Size / scale","new item scale is displayed")
has(newItemText,"Yes","boolean loss values are translated")
assert(not newItemText:find("note_as_standard_text",1,true),"reason identifier is hidden")

local staleConfirm=panel.confirm
eq(Review.handleEscape(owner),true,"escape closes the review")
eq(accepted,0,"escape does not accept")
eq(#owner.children,0,"closed panel is removed")
eq(owner._cmlExportReviewState.result,nil,"closed review releases result")
eq(owner._cmlExportReviewState.accept,nil,"closed review releases callback")
eq(Review.open(owner,result,function() accepted=accepted+1 end),true,"review reopens")
staleConfirm:click()
eq(accepted,0,"old button cannot accept a new review")
panel=owner._cmlExportReviewState.panel
panel.confirm:click()
panel.confirm:click()
eq(accepted,1,"confirm accepts only once")
eq(owner._cmlExportReviewState.panel,nil,"confirmation closes the panel")

local emptyOwner=makeOwner(230,175)
local emptyResult={skipped=7,differences={}}
eq(Review.open(emptyOwner,emptyResult),true,"empty review opens")
local emptyPanel=emptyOwner._cmlExportReviewState.panel
local emptyParts={}
repeat
    emptyPanel.drawn={}
    render(emptyPanel)
    for lineIndex=2,#emptyPanel.drawn do emptyParts[#emptyParts+1]=emptyPanel.drawn[lineIndex] end
until not Review.stepPage(emptyOwner,1)
local emptyText=table.concat(emptyParts,"\n"):gsub("\n","")
has(emptyText,"No simplifications to review","empty state is visible")
has(emptyText,"Skipped items: 7","empty state still reports skipped items")
eq(Review.close(emptyOwner),true,"empty review closes")

local shortOwner=makeOwner(188,135)
eq(Review.open(shortOwner,result),true,"small high-font review opens")
local shortPanel=shortOwner._cmlExportReviewState.panel
for _,button in ipairs({shortPanel.previousItem,shortPanel.nextItem,shortPanel.previousPage,
    shortPanel.nextPage,shortPanel.confirm,shortPanel.closeBtn}) do
    assert(button.x>=0 and button.x+button.width<=shortPanel.cardWidth,
        "button remains within card width")
    assert(button.height>=fontHeight,"large-font controls fit a full line")
    assert(button.y>=0 and button.y+button.height<=shortOwner.height,"button remains within owner height")
end
shortPanel.drawn={}
shortPanel.drawnY={}
render(shortPanel)
for _,line in ipairs(shortPanel.drawn) do
    assert(type(line)=="string","large-font content remains textual")
end
for index=2,#shortPanel.drawn do
    assert(shortPanel.drawnY[index]+fontHeight<=shortPanel.previousItem.y,
        "short-screen detail text stays above navigation buttons")
end
local originalSmallPanel=shortPanel
shortOwner.width=250
shortOwner.height=250
originalSmallPanel:prerender()
shortPanel=shortOwner._cmlExportReviewState.panel
assert(shortPanel~=originalSmallPanel,"owner resize rebuilds panel layout")
eq(shortPanel.width,shortOwner.width,"resized overlay width follows owner")
eq(shortPanel.height,shortOwner.height,"resized overlay height follows owner")
fontHeight=34
local originalLargePanel=shortPanel
originalLargePanel:prerender()
shortPanel=shortOwner._cmlExportReviewState.panel
assert(shortPanel~=originalLargePanel,"font-height change rebuilds panel layout")
eq(shortPanel.buttonHeight,math.max(22,fontHeight+6),"font-height change updates button layout")
fontHeight=26
Review.close(shortOwner)
local fresh=makeOwner(660,565)
local sample={kind="text",text="Upstairs\nDownstairs",layerID="text-note",rotation=17,anchorX=0,anchorY=0,
    applyZoom=true,matchPerspective=true,minZoom=0,maxZoom=24}
local after={};for k,v in pairs(sample) do after[k]=v end;after.text="Upstairs Downstairs";after.minZoom=13
assert(Review.open(fresh,{differences={{fromCanvas=true,itemId="office",original=sample,new=after,
    losses={{field="text",reason="whitespace_normalized",original=sample.text,new=after.text}}}}}))
local single=fresh._cmlExportReviewState.panel;render(single)
assert(single.column and single.card.closeButton,"wide review compares source and output side by side")
local visible=table.concat(single.drawn,"\n")
has(visible,"Canvas draft");has(visible,"Min zoom: 0 -> 13");has(visible,"Whitespace normalized")
assert(not visible:find("Empty",1,true) and not visible:find("Direction",1,true) and not visible:find("Text field",1,true))
assert(not Review.stepPage(fresh,1));Review.close(fresh)

local literal="L\r\n\r\nRight\\nend\r"
local raw={kind="text",text=literal}
local preservation={differences={{itemId="kept",fromCanvas=true,original=raw,new={kind="text",text="plain"}}}}
assert(Review.open(owner,preservation))
local narrow=owner._cmlExportReviewState.panel
local body={}
repeat
    render(narrow)
    for i=2,#narrow.drawn do
        body[#body+1]=narrow.drawn[i]
        assert(#narrow.drawn[i]*13<=narrow.bodyWidth-2*narrow.inset,"line fits measured body width")
    end
until not Review.stepPage(owner,1)
has(table.concat(body,"\n"),"L\n\nRight\\nend\n\n","blank lines and literal backslashes survive paging")
eq(raw.text,literal,"review never changes the source text")
narrow.card.closeButton:click()
assert(not Review.isOpen(owner) and narrow.card._cmlFrame.disposed,"header closes and disposes the review")
assert(Review.open(owner,result,function() accepted=accepted+1 end))
assert(Review.step(owner,1))
local old=owner._cmlExportReviewState.panel
Review.reflow(owner,function() return result end)
eq(owner._cmlExportReviewState.index,2,"resize preserves the selected item")
old.confirm:click()
eq(accepted,1,"old confirmation cannot submit after resize")
Review.reflow(owner,function() return {} end)
assert(not Review.isOpen(owner),"a replacement export invalidates the old review")
-- Force each token across the measured boundary (22 characters in this card).
local wideToken=string.rep("A",45)
local sampleText=table.concat({"data", "1234567890123456789 0.2", "1234567890123456789 #002211",
    "1234567890123456789 pharmacy", "1234567890123456789 text-note", "123456789012345678 (Layer: text-note)",
    "Test 123; Strength: 0.2",wideToken},"\n")
local tokenSource={kind="text",text=sampleText}
assert(Review.open(owner,{differences={{fromCanvas=true,itemId="tokens",original=tokenSource}}}))
local rows={}
for _,page in ipairs(owner._cmlExportReviewState.pageCache.pages) do
    for _,row in ipairs(page) do
        if row.tone=="draft" then
            assert(row.w<=owner._cmlExportReviewState.panel.bodyWidth-8,"token wrapping respects available width")
            assert(row.text:sub(-1)~="(","no dangling opening parenthesis")
            rows[#rows+1]=row.text
        end
    end
end
local joined=table.concat(rows,"\n")
for _,token in ipairs({"0.2","#002211","pharmacy","text-note","(Layer: text-note)","Strength: 0.2"}) do
    has(joined,"\n"..token.."\n","complete token: "..token)
end
has(table.concat(rows,""),wideToken,"oversized identifiers remain complete")
assert(#rows[#rows]>1,"oversized identifier avoids a one-character final row")
eq(tokenSource.text,sampleText,"word wrapping leaves the export intact")
Review.close(owner)
local Theme=require("CML_Theme")
assert(Theme.setPreferences({uiMode="classic"}))
assert(Review.open(fresh,preservation))
local classic=fresh._cmlExportReviewState.panel
render(classic)
assert(classic.confirm.displayBackground and not classic.column and classic.inset==0,"classic uses native buttons and plain text")
classic.closeBtn:click()
assert(not Review.isOpen(fresh))
print("P5 export review translation, pagination, input blocking, layout cache, stale controls, empty state, and large-font bounds passed")
