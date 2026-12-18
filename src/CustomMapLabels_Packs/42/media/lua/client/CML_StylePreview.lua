local Sample=require("CML_LiveSample")
local Preview={change=Sample.change}

function Preview.filter(ui,items)
    local w=ui and ui._cmlStyle
    if not w then return end
    w.live=nil
    local uid=w.model.base[w.model.focus].uid
    for i,item in ipairs(items) do
        if item.uid==uid then table.remove(items,i); break end
    end
end

function Preview.render(ctx)
    local w=ctx.mapUI and ctx.mapUI._cmlStyle
    if not w then return end
    local s=w.model.base[w.model.focus]
    Sample.render(ctx,w,{uid=s.uid,kind=s.kind,packId=w.model.row.entry.packId,
        regionId=w.model.row.regionId,symbolId=s.id},ctx.scaleMultiplier)
end

return Preview
