-- A view-only layer over the current map. In particular, a player's notes
-- are never claimed by SymbolTracker. Only this short-lived lease can change
-- their in-memory visible flag. The original text and style remain untouched.
local Tracker=require("CML_SymbolTracker")
local Renderer=require("CML_LabelRenderer")
local Theme=require("CML_Theme")
local Fonts=require("CML_CanvasFonts")
local M={}
local provider,current
local function any(t) for _ in pairs(t) do return true end;return false end
function M.setProvider(p) provider=p end
local function option(a,key)
    if not a or not a.getBoolean then return true end
    local ok,v=pcall(a.getBoolean,a,key)
    return ok and v==true
end
local function tool(u) return u and u.symbolsUI and u.symbolsUI.currentTool end
local function textFonts()
    local labels=Theme.getMapFont()
    return labels,Theme.getNotesFont and Theme.getNotesFont() or labels,Theme.getPackFont and Theme.getPackFont() or labels
end
local function classify(s,private)
    if s:isShared()~=false or s:isUserDefined()~=private then return false end
    if not private then return true end
    if s:isText()~=true or s:isTexture()~=false then return false end
    local key=s:getUntranslatedText()
    if key~=nil and key~="" then return false end
    local client=false
    if isClient then client=isClient() end
    if client~=false and (client~=true or s:canClientModify()~=true) then return false end
    return Tracker.isTrackableText(s:getTranslatedText())
end
local function identity(sym,lease)
    if sym:isUserDefined()~=lease.private or sym:isShared()~=false then return false end
    local fp,known=Tracker.buildFingerprint(sym)
    if not known then return nil end
    return fp==lease.fp
end
local function restoreOne(sym,lease)
    local same=identity(sym,lease)
    if same==nil then return false end
    if same then sym:setVisible(true) end
    return true
end
local function release(st)
    if not st or not any(st.hidden) then return true end
    -- A removed/recycled wrapper must never acquire an old instance's flags.
    local api=st.api
    local present={}
    local ok=pcall(function()
        local n=api:getSymbolCount()
        for i=0,n-1 do
            local s=api:getSymbolByIndex(i)
            if s and st.hidden[s] then present[s]=true end
        end
        assert(n==api:getSymbolCount())
    end)
    if not ok then return false end
    local failures={}
    for s,v in pairs(st.hidden) do
        if present[s] then
            local good,done=pcall(restoreOne,s,v)
            if not good or not done then failures[s]=v end
        end
    end
    st.hidden=failures
    return not any(failures)
end
function M.release()
    local st=current
    if not st then return true end
    local ok=release(st)
    st.ui._cmlForcedLabelFrame=nil
    st.paused=true
    if ok then current=nil end
    return ok
end
function M.reset()
    M.release();current=nil
    if provider and provider.reset then pcall(provider.reset) end
end
function M.pause(u)
    if not current or current.ui~=u then return false end
    local need=current.manage or any(current.hidden)
    if need then
        local restored=M.release()
        if provider and provider.pause then pcall(provider.pause,u) end
        return true,restored
    end
    return false,true
end
local function classifyDuplicate(s,private)
    if s:isShared()~=false or s:isUserDefined()~=private then return false end
    local text,texture=s:isText(),s:isTexture()
    if type(text)~="boolean" or type(texture)~="boolean" or text==texture then return false end
    if not private then return true end
    local client=false
    if isClient then client=isClient() end
    if client~=false and (client~=true or s:canClientModify()~=true) then return false end
    if text then
        local key=s:getUntranslatedText()
        if key~=nil and key~="" then return false end
        return Tracker.isTrackableText(s:getTranslatedText())
    end
    local sid=type(s.getSymbolID)=="function" and s:getSymbolID() or nil
    return type(sid)=="string" and sid~=""
end
local function hide(st,src)
    local s=src.sym
    local isIcon=src.kind=="native_icon"
    local okClass=isIcon and classifyDuplicate(s,true) or classify(s,src.kind=="native")
    if not s.setVisible or not okClass or s:isVisible()~=true then return false end
    local fp,valid=Tracker.buildFingerprint(s)
    if not valid or not fp then return false end
    local lease={private=src.kind=="native" or isIcon,fp=fp}
    st.hidden[s]=lease
    local ok=pcall(function() s:setVisible(false);assert(s:isVisible()==false) end)
    if ok then return true end
    local good,restored=pcall(restoreOne,s,lease)
    if good and restored then st.hidden[s]=nil end
    return false
end
-- Reversibly lease-hide an exact-identity duplicate (text or texture) whose
-- display is currently superseded by an enabled vector pack. Never deletes or
-- mutates map_symbols.bin; restored on release, pause, tool switch, or pack off.
function M.suppressDuplicate(st,s)
    if not st or st.paused or st.editing or not st.symbols or not s then return false end
    if st.hidden[s] then
        local src=st.bySymbol[s]
        if src then src.suppressedDuplicate=true end
        return true
    end
    if type(s.setVisible)~="function" or type(s.isVisible)~="function" then return false end
    local okUser,private=pcall(function() return s:isUserDefined() end)
    if not okUser or type(private)~="boolean" then return false end
    if private and st.blocked then return false end
    if private and st.links and st.links.bySymbol and st.links.bySymbol[s] then return false end
    local okCls,eligible=pcall(classifyDuplicate,s,private)
    if not okCls or not eligible then return false end
    local okVis,vis=pcall(function() return s:isVisible() end)
    if not okVis or vis~=true then return false end
    local fp,valid=Tracker.buildFingerprint(s)
    if not valid or not fp then return false end
    local lease={private=private,fp=fp,duplicate=true}
    st.hidden[s]=lease
    local ok=pcall(function() s:setVisible(false);assert(s:isVisible()==false) end)
    if ok then
        local src=st.bySymbol[s]
        if src then src.suppressedDuplicate=true end
        return true
    end
    local good,restored=pcall(restoreOne,s,lease)
    if good and restored then st.hidden[s]=nil end
    return false
end
function M.isSuppressedDuplicate(st,s)
    local lease=st and s and st.hidden and st.hidden[s]
    return lease~=nil and lease.duplicate==true
end
function M.isCurrentSuppressedDuplicate(s)
    return M.isSuppressedDuplicate(current,s)
end
function M.begin(u,api,enabled,capture,dirty)
    if not u or not u.mapAPI then return end
    local modern=enabled and Theme.modernMode()
    local editing=tool(u)~=nil
    local font,notesFont,packFont=textFonts()
    local st={ui=u,api=api,hidden={},items={},bySymbol={},capture=capture,editing=editing,
        symbols=option(u.mapAPI,"Symbols"),places=option(u.mapAPI,"PlaceNames"),dirty=dirty,
        notes={onRotationFailure=dirty},font=font,notesFont=notesFont,packFont=packFont,fontRev=Fonts.poll(),
        fontEnvironment=Fonts.environmentRevision()}
    current=st
    if provider and provider.start then
        local ok,allowed=pcall(provider.start,u,st)
        st.linked=ok and allowed==true
        st.blocked=not ok or st.blocked
    end
    local style=Theme.getBigLabelStyle()
    local typography=modern and style.id~="vanilla_print"
    st.modernNotes=typography and Theme.modernText("native")
    st.modernPack=typography and Theme.modernText("pack")
    st.manage=modern and (st.modernNotes or st.modernPack or st.linked)
    st.active=st.manage and not editing and st.symbols
    st.private=st.active and not st.blocked and (st.modernNotes or st.linked)
    st.ctx={ui=u,api=u.mapAPI,symbols=api,layers={},forceModern=true,note=true,style=style}
    return st
end
local function register(st,kind,s,key,title,overlay,raw)
    if not s or st.bySymbol[s] then return end
    if kind=="native" then
        if not st.private or s:isVisible()~=true then return end
        if classify(s,true) then
            title=s:getTranslatedText()
        elseif st.linked and classifyDuplicate(s,true) and s:isTexture()==true then
            kind="native_icon"
            title=s:getSymbolID()
        else return end
    end
    local src={kind=kind,sym=s,key=key,title=title,overlay=overlay,raw=raw}
    st.items[#st.items+1]=src
    st.bySymbol[s]=src
end
function M.add(st,kind,s,key,title,overlay,raw)
    if not st or (not provider and not overlay and not st.active) then return end
    pcall(register,st,kind,s,key,title,overlay,raw)
end
local function styleNote(st,src)
    local s=src.sym
    if not s:isText() or s:isVisible()~=true then return end
    local p=st.capture(s)
    if not p or not (p.scale>0) then return end
    local cc=s:hasCustomColor()
    if type(cc)~="boolean" then return end
    p.explicitInk,p.inherit=cc,not cc
    p.groundOverride=p.matchPerspective
    if p.minZoom<0 then p.minZoom=0 end
    if p.maxZoom<0 then p.maxZoom=24 end
    st.ctx.mapFont=src.kind=="native" and st.notesFont or st.packFont
    local rec=Renderer.prepare(p,src.title,nil,st.ctx)
    if not rec or not rec.scaleGroup or not hide(st,src) then return end
    src.overlay,src.forced=rec,true
    st.notes[#st.notes+1]=rec
end
function M.finish(st,overlays,complete)
    if not st then return end
    local removed={}
    local offered=st.active and st.linked and complete and provider and provider.candidate
    if offered and provider.prepare and not pcall(provider.prepare,st.ui,st) then offered=nil end
    st.verified=offered and true or false
    local usable=st.active and Renderer.available(st.ui,true)
    for _,src in ipairs(st.items) do
        if not src.suppressedDuplicate then
            local chosen
            if offered then
                local ok,item=pcall(offered,st.ui,src,st)
                if ok and item then
                    local kept,hidden=true,src.overlay~=nil
                    if not hidden then kept,hidden=pcall(hide,st,src) end
                    if kept and hidden then
                        chosen=true
                        if src.overlay then removed[src.overlay]=true end
                        src.replaced=item
                    end
                end
            end
            if not chosen and usable and ((src.kind=="native" and st.modernNotes) or (src.kind=="pack" and st.modernPack))
                and not (src.raw and src.raw.kind=="texture") then pcall(styleNote,st,src) end
        end
    end
    if any(removed) then
        local j=1
        for i=1,#overlays do
            if not removed[overlays[i]] then overlays[j]=overlays[i];j=j+1 end
        end
        for i=#overlays,j,-1 do overlays[i]=nil end
    end
    if provider and provider.finish then pcall(provider.finish,st.ui,st) end
end
function M.get(u) if current and current.ui==u and not current.paused then return current end end
function M.bounds(u,s)
    local st=M.get(u)
    local src=st and st.bySymbol[s]
    if not src or src.replaced or not src.overlay then return end
    local frame
    if src.forced then frame=u._cmlForcedLabelFrame else frame=u._cmlLabelFrame end
    if frame then return Renderer.bounds(src.overlay,frame) end
end
function M.check(u)
    local st=M.get(u)
    if not st then return false end
    -- Theme font changes must re-enter the sync path even when both faces
    -- are already loaded.  The old guard only watched async atlas revisions,
    -- so switching from one committed map font to another left the existing
    -- records bound to the previous adapter until some unrelated refresh.
    local font,notesFont,packFont=textFonts()
    if st.fontEnvironment~=Fonts.environmentRevision() then return true end
    if st.font~=font or st.notesFont~=notesFont or st.packFont~=packFont then return true end
    if (font~="native" or (st.modernNotes and notesFont~="native") or (st.modernPack and packFont~="native"))
        and st.fontRev~=Fonts.poll() then return true end
    if st.manage or any(st.hidden) then
        if st.editing~=(tool(u)~=nil) or st.symbols~=option(u.mapAPI,"Symbols") or st.places~=option(u.mapAPI,"PlaceNames") then return true end
    end
    if provider and provider.changed then
        local ok,dirty=pcall(provider.changed,u,st)
        if ok and dirty then return true end
    end
    return false
end
function M.render(u)
    local st=M.get(u)
    if not st or not st.active or #st.notes==0 then u._cmlForcedLabelFrame=nil;return end
    if not pcall(Renderer.render,u,st.notes,false,true) then
        u._cmlOverlayFailed=true
        M.pause(u);st.dirty(false)
    end
end
return M
