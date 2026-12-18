-- Preserve the public Packs API and the shared null/array/object identities.
local Json=require("CML_JsonCodec")
CustomMapLabels=CustomMapLabels or {}
CustomMapLabels.Json=Json
return Json
