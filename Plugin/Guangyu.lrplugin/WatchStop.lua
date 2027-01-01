_G.guangyuRunning=false
return {
  LrShutdownFunction=function(doneFunction)
    _G.guangyuRunning=false
    if doneFunction then doneFunction() end
  end
}
