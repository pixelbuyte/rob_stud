--!strict
-- Signal: a tiny pure-Lua event used between modules (no BindableEvents, no yielding).
-- Handlers run in their own thread (task.spawn), so a handler that yields never blocks Fire.

export type Connection = { Disconnect: (self: Connection) -> () }

export type Signal<T...> = {
	Connect: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Fire: (self: Signal<T...>, T...) -> (),
	DisconnectAll: (self: Signal<T...>) -> (),
}

local Signal = {}

function Signal.new<T...>(): Signal<T...>
	local handlers: { [number]: (T...) -> () } = {}
	local nextId = 0

	local self = {}

	function self.Connect(_: Signal<T...>, fn: (T...) -> ()): Connection
		nextId += 1
		local id = nextId
		handlers[id] = fn
		local connection = {}
		function connection.Disconnect(_: Connection)
			handlers[id] = nil
		end
		return connection :: Connection
	end

	function self.Fire(_: Signal<T...>, ...: T...)
		-- Copy first so handlers may connect/disconnect while firing.
		for _, fn in table.clone(handlers) do
			task.spawn(fn, ...)
		end
	end

	function self.DisconnectAll(_: Signal<T...>)
		table.clear(handlers)
	end

	return (self :: any) :: Signal<T...>
end

return Signal
