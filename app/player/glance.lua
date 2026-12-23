-- For the mpv behind the pictures at the seek bar: ends it when nobody has asked for one for half a minute.
local rest = mp.add_timeout(30, function() mp.command('quit') end)
mp.register_event('seek', function()
    rest:kill()
    rest:resume()
end)
