-- Render a detached focus sample through the normal ownership transaction.
-- Only scalar values and a registration token survive between frames.
local Engine=require("CML_Engine")
local Preview={}

-- Style:current returns a detached copy on both initial render and drag.
local function snapshot(w)
    local s=w.model:current()
    if w.constantLayer then
        s.layerID=w.constantLayer
        if w.always or w.pinned then s.minZoom,s.maxZoom=0,24 end
    end
    if w.inheritColor and (not w.always or not w.constantLayer or w.pinned) then s.r,s.g,s.b,s.a=0,0,0,0 end
    return s
end

local function apply(sym,s,mult)
    s.scale=s.scale*mult
    Engine.applySymbolProps(sym,s)
end

function Preview.render(ctx,w,meta,mult)
    w.live,w.missing=nil,nil
    if not ctx.masterOn then return end
    local s=snapshot(w)
    w.missing=s.kind=="texture" and not ctx.isTextureSymbolDefined(s.symbolId)
    if w.missing then return end
    local index
    local token={}
    local ok,err,fail=ctx.tracker:applyTransaction(ctx.symAPI,function(tx)
        local sym,record
        if s.kind=="text" then
            sym,record=tx.createTranslatedText(s.text,s.layerID,s.x,s.y,meta)
        else
            sym,record=tx.createTexture(s.symbolId,s.x,s.y,meta)
        end
        if not sym then return false end
        apply(sym,s,mult)
        if not tx.finalize(sym) then return false end
        index=ctx.symAPI:getSymbolCount()-1
        if index>=0 and ctx.symAPI:getSymbolByIndex(index)~=sym then
            -- Some API versions group symbols by layer instead of appending.
            local last=index
            index=-1
            for i=0,last-1 do
                if ctx.symAPI:getSymbolByIndex(i)==sym then index=i; break end
            end
        end
        if index<0 then return false end
        record.styleToken=token
        return true
    end)
    if ok then
        w.live={token=token,index=index,x=s.x,y=s.y,uid=s.uid,mult=mult}
    else
        ctx.stats.rollbackFailures=(ctx.stats.rollbackFailures or 0)+(fail or 0)
        ctx.addRenderDiag("warning","STYLE_SAMPLE_FAILED",meta.packId,s.uid,err)
    end
end

-- Never rebind a moved symbol's base fingerprint. Positions and target
-- switches go through a normal rebuild, once at the end of the gesture.
local function update(w,s)
    local handle=w.live
    local api=Engine._resolveMapSymbolsAPI(w.map)
    if not api or handle.index>=api:getSymbolCount() then return false end
    local sym=api:getSymbolByIndex(handle.index)
    local tracker=Engine._tracker
    local rec=tracker.owned[sym]
    if not rec or rec.styleToken~=handle.token or not tracker:isOwned(api,sym) then return false end
    local ok=pcall(apply,sym,s,handle.mult)
    -- Recheck ownership even on a partial setter failure.
    local valid=tracker:finalize(api,sym)
    return valid and ok
end

function Preview.change(w,finish)
    local s=snapshot(w)
    local h=w.live
    if h and h.uid==s.uid and h.x==s.x and h.y==s.y then
        local ok,updated=pcall(update,w,s)
        if ok and updated then return end
        w.live=nil
    end
    if finish then
        w.live=nil
        Engine.markDirty(false)
    end
end

return Preview
