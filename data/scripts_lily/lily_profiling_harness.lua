--[[
profiling_harness.lua -- v2: enter/exit manual timing

How it works:
  1. Inside each hot handler (SHIP_LOOP, CREW_LOOP), add:
       mods.lilyinno.profiler.enter("label")
     at the top of the handler body, and:
       mods.lilyinno.profiler.exit("label")
     just before the closing 'end' of that handler.

  2. Toggle profiling with:
       mods.lilyinno.profiler.enabled = true

  3. Reports print to FTL console every 5 seconds.
--]]

if not mods.lilyinno then mods.lilyinno = {} end
if not mods.lilyinno.profiler then
    mods.lilyinno.profiler = {
        enabled  = false,
        sortBy   = "percent",  -- sort key for report: "percent", "total", "calls", "max", "avg", "perframe"
        _records = {},
        _stack   = {},
        _timer   = 0,
        _interval= 5.0,
        _frames  = 0,
        _time_inc= mods.multiverse.time_increment,
        _onReport= nil,  -- optional callback called at end of report
        _onReset = nil,  -- optional callback called after reset
    }
end

local P = mods.lilyinno.profiler

function P.enter(label)
    if not P.enabled then return end
    table.insert(P._stack, { label = label, start = os.clock() })
end

function P.exit(label)
    if not P.enabled then return end
    local entry = table.remove(P._stack)
    if not entry then return end
    if entry.label ~= label then
        table.insert(P._stack, entry)
        return
    end
    local elapsed = os.clock() - entry.start
    local rec = P._records[label]
    if not rec then
        rec = { calls = 0, total = 0, max = 0, min = 1e9 }
        P._records[label] = rec
    end
    rec.calls = rec.calls + 1
    rec.total = rec.total + elapsed
    if elapsed > rec.max then rec.max = elapsed end
    if elapsed < rec.min then rec.min = elapsed end
end

function P.report()
    if not next(P._records) then
        print("[PROFILE] No data collected yet.")
        return
    end
    -- Compute derived fields and collect into sortable array
    local list = {}
    for label, rec in pairs(P._records) do
        local totalMs = rec.total * 1000
        local avgMs   = (rec.total / rec.calls) * 1000
        local maxMs   = rec.max * 1000
        local perframe = (rec.total / P._frames) * 1000
        local percent  = (rec.total / P._timer) * 100
        list[#list+1] = {
            label = label,
            calls = rec.calls,
            total = totalMs,
            avg   = avgMs,
            max   = maxMs,
            perframe = perframe,
            percent  = percent,
        }
    end
    -- Sort by configured key (default: percent), descending
    local sortKey = P.sortBy or "percent"
    table.sort(list, function(a, b)
        return (a[sortKey] or 0) > (b[sortKey] or 0)
    end)
    print("=== PROFILING REPORT ===")
    print(string.format("%-24s %8s %12s %12s %10s %16s %12s",
        "Label", "Calls", "Total(ms)", "Avg(ms)", "Max(ms)", "per frame (ms)", "% total"))
    for _, e in ipairs(list) do
        print(string.format("%-24s %8d %12.3f %12.3f %10.3f, %10.3f, %14.3f",
            e.label, e.calls, e.total, e.avg, e.max, e.perframe, e.percent))
    end
    print(string.format("%16s %8d \n%16s %10.2f \n%16s %10.2f \n%16s %10.2f ms",
    "TICKS: ", P._frames, "TIME: ", P._timer, "AVG FPS: ", P._frames / P._timer, "AVG FRAME TIME: ", 1000 * P._timer / P._frames))
    print("=== END REPORT ===")
    if P._onReport then P._onReport() end
end

function P.reset()
    P._records = {}
    P._timer = 0
    P._frames = 0
    if P._onReset then P._onReset() end
end

function P.tick()
    if not P.enabled then return end
    P._timer = P._timer + P._time_inc()
    P._frames = P._frames + 1
    if P._timer >= P._interval then
        P.report()
        P.reset()
    end
end

print("[PROFILER v2] Loaded. Toggle: mods.lilyinno.profiler.enabled = true")
