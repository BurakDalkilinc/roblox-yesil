--!strict
-- Paylaşılan olay sınıfı: Signal.new(), :Connect, :Once, :Fire, :Wait.
-- Bağlantı nesnesinde Disconnect hem conn:Disconnect() hem conn.Disconnect() olarak çağrılabilir.

export type Connection = { Disconnect: (...any) -> () }

local Signal = {}
Signal.__index = Signal

function Signal.new()
	return setmetatable({ _handlers = {} :: { [{}]: (...any) -> () } }, Signal)
end

function Signal:Connect(fn: (...any) -> ()): Connection
	local key = {}
	self._handlers[key] = fn
	return {
		Disconnect = function()
			self._handlers[key] = nil
		end,
	}
end

function Signal:Once(fn: (...any) -> ()): Connection
	local conn: Connection
	conn = self:Connect(function(...)
		conn.Disconnect()
		fn(...)
	end)
	return conn
end

function Signal:Fire(...)
	for _, fn in self._handlers do
		task.spawn(fn, ...)
	end
end

function Signal:Wait(): ...any
	local thread = coroutine.running()
	self:Once(function(...)
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

return Signal
