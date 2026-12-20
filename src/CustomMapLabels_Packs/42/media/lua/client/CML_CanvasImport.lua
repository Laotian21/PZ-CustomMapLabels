-- Only canvas data and local merge baselines participate in this transaction.
-- A combined share exposes its validated pack for explicit, separate import.
local Store=require("CML_CanvasStore")
local Share=require("CML_CanvasShare")
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Import={}
-- A receipt-only merge has no history step of its own. Keep its replay
-- boundary on both stacks without changing any historical item mappings.
local function advanceHistory(stack,receipt)
    for _,entry in ipairs(stack) do
        if entry.receiptSource==receipt.boardId and entry.receipt and entry.receipt.revision<receipt.revision then
            local updated={}
            for k,v in pairs(entry.receipt) do updated[k]=v end
            updated.revision=receipt.revision
            entry.receipt=updated
        end
    end
end
local function history(c,entry,current)
    local session=Store.forDocument(c.doc)
    if not session then return end
    local receipts=session.receipts
    local sourceId=entry.receiptSource
    if sourceId then
        -- Other senders may have advanced without creating an undo step.
        current.receiptSource=sourceId
        current.receipt=receipts[sourceId]
        receipts={}
        for id,r in pairs(session.receipts) do receipts[id]=r end
        receipts[sourceId]=entry.receipt
    end
    local items={}
    for _,v in ipairs(c.doc.items) do items[v.id]=v end
    -- History stamps restored objects with a fresh revision. Refresh only
    -- exact matches modulo that stamp, preserving genuine local changes.
    local refreshed
    for source,r in pairs(receipts) do
        for id,mapping in pairs(r.items) do
            local item=items[mapping.localId]
            if item and item.revision==c.doc.revision then
                local baseline=Json.decode(mapping.baseline,{maxLength=Model.MAX_CHARS})
                baseline.revision=item.revision
                local encoded=Json.encode(item)
                if Json.encode(baseline)==encoded then
                    refreshed=refreshed or Model.clone(receipts)
                    refreshed[source].items[id].baseline=encoded
                end
            end
        end
    end
    session.receipts=refreshed or receipts
end
function Import.bind(c)
    if not c or not Store.forDocument(c.doc) then return false end
    c.onHistory=history
    return true
end
local function plan(c,decoded,mode,region)
    if type(c)~="table" or c.gesture or type(decoded)~="table" then return nil,"canvas unavailable" end
    local session=Store.forDocument(c.doc)
    if not Store.isCurrent(session) then return nil,"canvas context changed" end
    local doc,receipt,report=Share.planImport(c.doc,decoded,session.receipts,mode,region)
    if not doc then return nil,receipt end
    report.packJson=decoded.packJson
    return doc,receipt,report,session
end
function Import.preview(c,decoded,mode,region)
    local doc,err,report=plan(c,decoded,mode,region)
    if not doc then return nil,err end
    return report
end
function Import.apply(c,decoded,mode,region)
    local doc,receipt,report,session=plan(c,decoded,mode,region)
    if not doc then return false,receipt end
    if report.added+report.updated==0 then
        -- A newer share can omit items or contain only unchanged objects.
        -- Persist its replay boundary without adding an empty undo step.
        if mode=="merge" and (not region or report.outside==0) and receipt.revision>session.receipts[receipt.boardId].revision then
            local receipts={}
            for id,r in pairs(session.receipts) do receipts[id]=r end
            receipts[receipt.boardId]=receipt
            local ok,err=Store.commitImport(session,c.doc,receipts)
            if not ok then return false,err end
            advanceHistory(c.undo,receipt)
            advanceHistory(c.redo,receipt)
        end
        return true,report
    end
    local before=c:snapshot()
    local selected=c:selectionIds()
    local receipts={}
    for id,r in pairs(session.receipts) do receipts[id]=r end
    -- Detached copies leave the original receipt and its undo history intact.
    if receipt then
        before.receiptSource=receipt.boardId
        before.receipt=receipts[receipt.boardId]
        receipts[receipt.boardId]=receipt
    end
    for i,item in ipairs(c.doc.items) do
        if doc.items[i].id==item.id and doc.items[i].revision==item.revision then doc.items[i]=item end
    end
    local ok,err=Store.commitImport(session,doc,receipts)
    if not ok then return false,err end
    -- A merge may reorder items or move the primary to another layer.
    -- Never reconstruct the selection from post-import slots or stale IDs.
    if #selected~=before.size or not c:setSelection(selected,before.selected) then c:clearSelection() end
    Import.bind(c)
    c:recordSnapshot(before)
    return true,report
end
return Import
