local uiText=require("CML_GlyphFallback").translate
-- Read-only guide hosted by the existing desk. No map or pack reads.
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local Guide={}
local topics={"Keys","Coverage","Duplicates","Export","Update","Edit","Areas","Overlap"}
local function tr(name) return uiText("UI_CML_Guide_"..name) end

-- Keep Latin words together. The shared wrapper handles CJK and long words.
local function wrap(text,width)
    -- A Chinese phrase can span many words with only one space before a key
    -- name. Fill the line before wrapping instead of breaking at that space.
    for i=1,#text do
        if string.byte(text,i)>127 then return Util.wrapTextLines(UIFont.Small,text,width,#text+1) end
    end
    local lines,cur={},""
    local pos=1
    while pos<=#text do
        local stop=text:find(" ",pos,true) or (#text+1)
        local word=text:sub(pos,stop-1)
        pos=stop+1
        local candidate=cur=="" and word or cur.." "..word
        if cur~="" and Util.measureTextWidth(UIFont.Small,candidate)>width then
            lines[#lines+1]=cur
            cur=word
        else
            cur=candidate
        end
        if Util.measureTextWidth(UIFont.Small,cur)>width then
            local split=Util.wrapTextLines(UIFont.Small,cur,width,#cur+1)
            for i=1,#split-1 do lines[#lines+1]=split[i] end
            cur=split[#split] or ""
        end
    end
    if cur~="" then lines[#lines+1]=cur end
    return lines
end

Guide.wrap=wrap

function Guide.select(w,index)
    w.topic,w.page,w.zones=index,1,{}
    local pages={{}}
    local key=topics[index]
    local width=w.width-w.left-28
    local capacity=math.max(2,math.floor((w.height-2*w.h-38)/w.lineH))
    local sections=key=="Keys" and 5 or (key=="Coverage" or key=="Export" or key=="Update") and 4 or 3
    for i=1,sections do
        local heading=wrap(tr(key..i.."Title"),width)
        local body=wrap(tr(key..i),width)
        local page=pages[#pages]
        local n=#heading+#body
        if #page>0 and #page+1+math.min(n,capacity)>capacity then
            page={}
            pages[#pages+1]=page
        end
        if #page>0 then page[#page+1]={text=""} end
        for j=1,n do
            if #page==capacity then
                page={}
                pages[#pages+1]=page
            end
            page[#page+1]={title=j<=#heading,text=heading[j] or body[j-#heading]}
        end
    end
    w.guidePages=pages
end

function Guide.turn(w,delta)
    w.page=math.max(1,math.min(#w.guidePages,w.page+delta))
    w.zones={}
end

function Guide.render(w)
    local h,x=w.h,w.left
    local y=h+16
    local bottom=w.height-h-10
    local pal=Theme.current().colors
    if not Theme.isClassic() then
        local bg=pal.content1
        w:drawRect(x,y-4,w.width-x-10,bottom-y-5,1,bg.r,bg.g,bg.b)
    end
    for i,key in ipairs(topics) do
        w:btn(12,y+(i-1)*h,x-28,tr(key),"topic",i,w.topic==i)
    end
    local edge=pal.borderSubtle
    w:drawRect(x-8,y,1,bottom-y-6,edge.a,edge.r,edge.g,edge.b)
    for _,line in ipairs(w.guidePages[w.page]) do
        if line.title then
            w:drawRect(x+1,y+2,3,w.lineH-6,1,pal.accent.r,pal.accent.g,pal.accent.b)
            w:drawText(line.text,x+12,y,pal.accent.r,pal.accent.g,pal.accent.b,1,UIFont.Small)
        else
            w:drawText(line.text,x+12,y,pal.fgPrimary.r,pal.fgPrimary.g,pal.fgPrimary.b,1,UIFont.Small)
        end
        y=y+w.lineH
    end
    w:btn(12,bottom,x-28,uiText("UI_CML_Manage_back"),"back")
    local n=#w.guidePages
    if n>1 then
        if w.page>1 then w:btn(x+12,bottom,48,"<","turn",-1) end
        w:label(x+70,bottom,w.width-x-148,w.page.." / "..n)
        if w.page<n then w:btn(w.width-60,bottom,48,">","turn",1) end
    end
end

function Guide.open(manager,cls,ui)
    ui=ui or (manager and manager.worldMap)
    if not ui or ui._cmlDesk or (manager and manager:isBlockedByModal()) then return false end
    local fh=Util.getFontHeight(UIFont.Small)
    local h=math.max(30,fh+14)
    local width=math.min(ui.width-24,math.max(820,fh*38))
    local height=math.min(ui.height-24,math.max(440,fh*23))
    local left=160
    for _,key in ipairs(topics) do
        left=math.max(left,math.ceil(Util.measureTextWidth(UIFont.Small,tr(key)))+46)
    end
    if height<(#topics+2)*h+42 or width-left<260 then
        if manager then manager:setStatus(uiText("UI_CML_Style_Screen"),true) end
        return false
    end
    local w=ISPanel.new(cls,math.floor((ui.width-width)/2),math.floor((ui.height-height)/2),width,height)
    w.ui,w.manager,w.mode=ui,manager,"guide"
    w.left,w.h,w.lineH=left,h,fh+6
    w.boxes,w.zones,w.labels={},{},{}
    w.backgroundColor={r=0.055,g=0.075,b=0.095,a=0.98}
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    Guide.select(w,manager and manager.toolMode and 3 or 1)
    w:attachDesk()
    w:initialise()
    w:addToUIManager()
    if w.setAlwaysOnTop then w:setAlwaysOnTop(true) end
    if manager then
        manager.confirmDeletePackId=nil
        manager:blurTools()
        manager:setVisible(false)
    end
    w:resume()
    return true
end

return Guide
