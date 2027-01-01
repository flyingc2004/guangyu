-- Only numerical deltas are accepted. The original photo and its settings are never written.
local M = {}
local floor,abs,min,max = math.floor, math.abs, math.min, math.max
local function bound(n,a,b) return max(a,min(b,n)) end
local function round(n) return floor(n+0.5) end
local function delta(t,key,range,minimum)
  local value = tonumber(t[key])
  assert(value and abs(value) <= range and value >= (minimum or -range) and value == value, '调整值无效，未提交。')
  return value
end
local function bump(base,key,n,low,high)
  if n==0 then return base[key] end
  assert(type(base[key])=='number','当前显影版本缺少 '..key..'，请检查处理版本。')
  return bound(round(base[key]+n),low,high)
end
-- Piecewise-linear offset, keeping any hand-placed knots in the original point curve.
local function adjustedCurve(curve,amount)
  if amount==0 then return curve end
  if type(curve)~='table' or #curve<4 then curve={0,0,255,255} end
  local xs,ys={},{}
  for i=1,#curve,2 do
    local x=curve[i]; if not ys[x] then xs[#xs+1]=x end; ys[x]=curve[i+1]
  end
  for _,x in ipairs({0,64,128,192,255}) do
    if not ys[x] then
      local prevX,prevY=curve[1],curve[2]
      local y=prevY
      for j=3,#curve,2 do
        local nx,ny=curve[j],curve[j+1]
        if x<=nx then
          if x>prevX and nx>prevX then y=prevY+(ny-prevY)*(x-prevX)/(nx-prevX) end
          break
        end
        prevX,prevY,y=nx,ny,ny
      end
      ys[x]=y; xs[#xs+1]=x
    end
  end
  table.sort(xs)
  local result={}
  for _,x in ipairs(xs) do
    local offset=amount*0.14*(1-x/255)*(1-x/255)
    result[#result+1]=x; result[#result+1]=bound(round(ys[x]+offset),0,255)
  end
  return result
end
local function tone(b,t,prefix,hue,amount)
  local hk,sk=prefix..'Hue',prefix..'Saturation'
  if amount<=0 then t[hk]=b[hk];t[sk]=b[sk];return end
  local oldH,oldS=b[hk] or hue,b[sk] or 0
  local d=((hue-oldH+540)%360)-180
  t[hk]=round(oldH+d*amount/(amount+oldS))%360
  t[sk]=bound(round(oldS+amount),0,100)
end
function M.settings(base,request,before)
  local t={}
  local ev=delta(request,'ev',2)
  assert(type(base.Exposure2012)=='number','仅支持使用新版显影处理的照片。')
  t.Exposure2012=ev==0 and base.Exposure2012 or bound(round((base.Exposure2012+ev)*100)/100,-5,5)
  for _,spec in ipairs({{'contrast','Contrast2012'},{'shadows','Shadows2012'},
       {'highlights','Highlights2012'},{'sat','Saturation'}}) do
    t[spec[2]]=bump(base,spec[2],delta(request,spec[1],100),-100,100)
  end
  local warm=delta(request,'warm',100)
  if warm==0 then
    t.WhiteBalance=base.WhiteBalance; t.Temperature=base.Temperature
    t.Tint=base.Tint; t.IncrementalTemperature=base.IncrementalTemperature
    t.IncrementalTint=base.IncrementalTint
  elseif type(base.Temperature)=='number' and base.Temperature>1000 then
    t.WhiteBalance='Custom'
    t.Temperature=bound(round(base.Temperature*(1+warm*0.003)),2000,50000)
    t.Tint=base.Tint
  else
    t.WhiteBalance='Custom'
    t.IncrementalTemperature=bound(round((base.IncrementalTemperature or 0)+warm*.44),-100,100)
    t.IncrementalTint=base.IncrementalTint
  end
  local fade=delta(request,'fade',100,0)
  t.ToneCurvePV2012=adjustedCurve(base.ToneCurvePV2012,fade)
  t.ToneCurveName2012=fade~=0 and "Custom" or base.ToneCurveName2012
  tone(base,t,'SplitToningShadow',delta(request,'lowHue',360,0),delta(request,'lowSat',50,0))
  tone(base,t,'SplitToningHighlight',delta(request,'highHue',360,0),delta(request,'highSat',50,0))
  -- Hosts may omit defaults. Reset a field first introduced by one of our previous
  -- writes, without touching unrelated fields or changing the original curve.
  if before then
    if before.ToneCurvePV2012 and not t.ToneCurvePV2012 then
      t.ToneCurvePV2012={0,0,255,255}
      t.ToneCurveName2012='Linear'
    end
    for _,key in ipairs({'IncrementalTemperature','IncrementalTint','SplitToningShadowHue',
      'SplitToningShadowSaturation','SplitToningHighlightHue','SplitToningHighlightSaturation'}) do
      if t[key]==nil and before[key]~=nil and base[key]==nil then t[key]=0 end
    end
  end
  return t
end
local function same(a,b)
  if a==b then return true end
  if type(a)=='number' and type(b)=='number' then return abs(a-b)<0.00001 end
  if type(a)~='table' or type(b)~='table' then return false end
  for k,v in pairs(a) do if not same(v,b[k]) then return false end end
  for k,_ in pairs(b) do if a[k]==nil then return false end end
  return true
end
M.same=same
function M.verify(read,desired)
  local bad={}
  for k,v in pairs(desired) do
    if k~='ToneCurveName2012' and not same(read[k],v) then bad[#bad+1]=k end
  end
  table.sort(bad)
  return table.concat(bad,', ')
end
return M
