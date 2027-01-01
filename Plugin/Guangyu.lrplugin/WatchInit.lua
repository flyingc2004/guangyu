-- Only accept explicit requests for the one catalog paired from Guangyu.
_G.guangyuRunning=true
if _PLUGIN then
  local start=require 'Foreground'
  start()
end
