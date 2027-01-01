-- A revision covers our write set plus the editing context. A raw SDK settings
-- table also contains render/cache metadata, which is not a revision identifier.
local Grade = require 'Grade'
local M = {}
local labels = {
  Exposure2012='曝光', Contrast2012='对比度', Highlights2012='高光',
  Shadows2012='阴影', Saturation='饱和度', WhiteBalance='白平衡',
  Temperature='色温', Tint='色调', IncrementalTemperature='色温', IncrementalTint='色调',
  ToneCurvePV2012='色调曲线', SplitToningShadowHue='阴影色相',
  SplitToningShadowSaturation='阴影饱和度', SplitToningHighlightHue='高光色相',
  SplitToningHighlightSaturation='高光饱和度', ProcessVersion='处理版本',
  CropTop='裁切', CropLeft='裁切', CropRight='裁切', CropBottom='裁切', CropAngle='裁切角度',
  MaskGroupBasedCorrections='蒙版', PaintBasedCorrections='画笔蒙版',
  CircularGradientBasedCorrections='径向渐变', GradientBasedCorrections='线性渐变',
  RetouchAreas='修复', CameraProfile='配置文件', ConvertToGrayscale='黑白转换',
  Whites2012='白色色阶', Blacks2012='黑色色阶', Texture='纹理', Vibrance='自然饱和度',
  Clarity2012='清晰度', Dehaze='去朦胧', Sharpness='锐化', LuminanceSmoothing='降噪',
  ToneCurvePV2012Red='红色曲线', ToneCurvePV2012Green='绿色曲线', ToneCurvePV2012Blue='蓝色曲线'
}
local function tracked(k)
  return labels[k] or k:match('^HueAdjustment') or k:match('^SaturationAdjustment')
    or k:match('^LuminanceAdjustment') or k:match('^ColorGrade') or k:match('^Parametric')
end
local function clone(v)
  if type(v)~='table' then return v end
  local t={}
  for k,item in pairs(v) do t[k]=clone(item) end
  return t
end
function M.snapshot(settings)
  assert(type(settings)=='table' and type(settings.Exposure2012)=='number',
    '尚未读到完整的显影参数，请稍后重试。')
  local snapshot={}
  for k,v in pairs(settings) do
    if type(k)=='string' and tracked(k) then snapshot[k]=clone(v) end
  end
  -- Keep the name for restoring the initial curve. Lightroom can rename the
  -- same set of knots when rendering, so compare the knots instead of the label.
  snapshot.ToneCurveName2012=settings.ToneCurveName2012
  return snapshot
end
function M.describe(keys)
  local names,seen={},{}
  for _,key in ipairs(keys) do
    local name=labels[key] or key
    if not seen[name] then names[#names+1]=name; seen[name]=true end
  end
  return table.concat(names,'、')
end
local function same(k,a,b)
  if k=='ToneCurveName2012' then return true end
  if Grade.same(a,b) then return true end
  if k:match('^SplitToning') and ((a==nil and b==0) or (b==nil and a==0)) then return true end
  if k=='SplitToningShadowHue' or k=='SplitToningHighlightHue' then
    return type(a)=='number' and type(b)=='number' and a%360==b%360
  end
  if k=='Exposure2012' and type(a)=='number' and type(b)=='number' then
    return math.abs(a-b)<0.0001
  end
  if k=='IncrementalTemperature' or k=='IncrementalTint' then
    return (a==nil and b==0) or (b==nil and a==0)
  end
  if k=='ToneCurvePV2012' then
    return Grade.same(a or {0,0,255,255},b or {0,0,255,255})
  end
  return false
end
-- Only an outstanding transition to the exact value just requested is allowed.
-- Once observed, it can never authorize a subsequent edit or undo.
function M.changed(before,now,pending)
  local keys,bad={},{}
  for k in pairs(before) do keys[k]=true end
  for k in pairs(now) do keys[k]=true end
  for k in pairs(keys) do
    if not same(k,before[k],now[k])
      and not (pending and pending[k]~=nil and same(k,pending[k],now[k])) then
      bad[#bad+1]=k
    end
  end
  table.sort(bad)
  return bad
end
function M.expected(before,patch)
  local pending={}
  for k,v in pairs(patch) do
    assert(tracked(k) or k=='ToneCurveName2012','存在未核对的调色参数，已暂停写入。')
    if not same(k,before[k],v) then pending[k]=clone(v) end
  end
  return pending
end
function M.observe(session,now)
  local changed=M.changed(session.before,now,session.pending)
  if #changed==0 then
    for k,v in pairs(session.pending) do
      if same(k,now[k],v) then session.pending[k]=nil end
    end
    session.before=now
  end
  return changed
end
function M.outstanding(session)
  local keys={}
  for k in pairs(session.pending) do keys[#keys+1]=k end
  table.sort(keys)
  return M.describe(keys)
end
return M
