-module(main).

-include_lib("wx/include/wx.hrl").

-export([start/0, loop/7]).

-define(SERVER, p2p_chat).
-define(ID_CONNECT, 101).
-define(ID_SEND, 102).
-define(ID_LOGIN, 103).
-define(ID_DISCONNECT, 104).

%% Start with: erl -s main
%% Each participant runs their own instance; enter another participant's
%% full node name (for example, erlnode@hostname) to connect directly.

%% Primary starting function. This calls the rest of the program asynchronously,
%% which allows the erl shell to be used while the process is running for hot swapping.
start() ->
	spawn(fun() -> process_user_input() end).

%% Creates the initial GUI and checks it's result; if successful, move on to the primary chat GUI
process_user_input() ->
	case start_login_gui() of
		{ok, Username, Cookie} ->
			case ensure_distribution("erlnode", Cookie) of
				ok ->
					register(?SERVER, self()),
					start_gui(Username);
				{error, Reason} ->
					io:format("Could not start Erlang distribution: ~p~n", [Reason]),
					{error, Reason}
			end;
		cancelled -> init:stop()
	end.

%% Creates the login GUI and waits for user input; returns 
%% {ok, Username, Cookie} if successful, or cancelled if the user closes the window.
%% This return value is takn from the login_loop function, which is called after the GUI is created.
start_login_gui() ->
	Wx = wx:new(),
	Frame = wxFrame:new(Wx, ?wxID_ANY, "Setup",
						[{size, {360, 220}}]),
		Panel = wxPanel:new(Frame),
	Sizer = wxBoxSizer:new(?wxVERTICAL),
	UsernameCtrl = wxTextCtrl:new(Panel, ?wxID_ANY, [{value, ""}]),
	CookieCtrl = wxTextCtrl:new(Panel, ?wxID_ANY,
								[{value, ""}, {style, ?wxTE_PASSWORD}]),
	Status = wxStaticText:new(Panel, ?wxID_ANY, "Enter your username and shared cookie."),
	LoginButton = wxButton:new(Panel, ?ID_LOGIN, [{label, "Start"}]),
	wxSizer:add(Sizer, wxStaticText:new(Panel, ?wxID_ANY, "Username"),
				[{flag, ?wxALL}, {border, 4}]),
	wxSizer:add(Sizer, UsernameCtrl,
				[{flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(Sizer, wxStaticText:new(Panel, ?wxID_ANY, "Cookie"),
				[{flag, ?wxALL}, {border, 4}]),
	wxSizer:add(Sizer, CookieCtrl,
				[{flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(Sizer, Status,
				[{flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(Sizer, LoginButton,
				[{flag, ?wxALIGN_RIGHT bor ?wxALL}, {border, 4}]),
	wxPanel:setSizer(Panel, Sizer),
	wxFrame:connect(Frame, close_window),
	wxButton:connect(LoginButton, command_button_clicked),
	wxFrame:show(Frame),
	login_loop(Wx, Frame, UsernameCtrl, CookieCtrl, Status).

%% Waits for user input in the login GUI; returns {ok, Username, Cookie} if successful, 
%% or cancelled if the user closes the window.
login_loop(Wx, Frame, UsernameCtrl, CookieCtrl, Status) ->
	receive
		#wx{id = ?ID_LOGIN,
			event = #wxCommand{type = command_button_clicked}} ->
			Username = string:trim(wxTextCtrl:getValue(UsernameCtrl)),
			Cookie = string:trim(wxTextCtrl:getValue(CookieCtrl)),
			case {Username, Cookie} of
				{[], _} ->
					wxStaticText:setLabel(Status, "Username cannot be empty."),
					login_loop(Wx, Frame, UsernameCtrl, CookieCtrl, Status);
				{_, []} ->
					wxStaticText:setLabel(Status, "Cookie cannot be empty."),
					login_loop(Wx, Frame, UsernameCtrl, CookieCtrl, Status);
				_ ->
					wxFrame:destroy(Frame),
					wx:destroy(),
					{ok, Username, Cookie}
			end;
		#wx{event = #wxClose{}} ->
			wxFrame:destroy(Frame),
			wx:destroy(),
			cancelled;
		_ ->
			login_loop(Wx, Frame, UsernameCtrl, CookieCtrl, Status)
	end.

%% Ensures that the Erlang distribution is started with a unique node name and the specified cookie.
ensure_distribution(Username, Cookie) ->
	try
		CookieAtom = list_to_atom(Cookie),
		case node() of
			nonode@nohost ->
				case ensure_epmd() of
					ok -> start_distribution(Username, CookieAtom, 1);
					Error -> Error
				end;
			CurrentNode ->
				{error, {already_distributed, CurrentNode}}
		end
	catch
		_:Reason -> {error, Reason}
	end.

%% Ensures EPMD is available, starting it when necessary.
%% You might wonder why this is using os:cmd, instead of just some native way of starting it
%% It's because there is no native way of starting this unless the program starts distributed
%% Which I can't do because I want the cookie to be part of the user input...
%% I am filled with hatred for epmd.
ensure_epmd() ->
	case net_adm:names() of
		{ok, _Names} -> ok;
		_ ->
			case os:find_executable("epmd") of
				false -> {error, epmd_not_found};
				_ ->
					os:cmd("epmd -daemon", #{exception_on_failure => true}),
					wait_for_epmd(10)
			end
	end.

%% This is probably a bad method. It waits for epmd to start
%% but it's just a looping static timer. I'll fix it later (probably)
wait_for_epmd(0) -> {error, epmd_start_failed};
wait_for_epmd(Attempts) ->
	case net_adm:names() of
		{ok, _Names} -> ok;
		_ ->
			timer:sleep(100),
			wait_for_epmd(Attempts - 1)
	end.

%% Starts the Erlang distribution with a unique node name based on the base name and index, and sets the cookie.
%% This function will recursively call if an existing node is found, incrementing the index each time.
%% Also this basename is always erlnode in the one spot I call this because to be honest it's simpler this way.
start_distribution(BaseName, Cookie, Index) ->
	NameString = case Index of
		1 -> BaseName;
		_ -> BaseName ++ integer_to_list(Index)
	end,
	Name = list_to_atom(NameString),
	case registered_node_name(NameString) of
		true -> start_distribution(BaseName, Cookie, Index + 1);
		false ->
			case net_kernel:start([Name, shortnames]) of
				{ok, _Pid} ->
					erlang:set_cookie(node(), Cookie),
					ok;
				Error ->
					case registered_node_name(NameString) of
						true -> start_distribution(BaseName, Cookie, Index + 1);
						false -> {error, Error}
					end
			end
	end.

%% Checks if a node name is already registered in the Erlang distribution.
registered_node_name(Name) ->
	case net_adm:names() of
		{ok, Names} -> lists:keymember(Name, 1, Names);
		_ -> false
	end.

%% Starts the main GUI for the chat application, initializes the necessary controls and event handlers, 
%% and enters the main loop to handle user interactions and messages. This takes the input username
%% to help identify each user in the chat.
start_gui(Username) ->
	Wx = wx:new(),
	%% Original name do not steal
	Frame = wxFrame:new(Wx, ?wxID_ANY, "WhysApp",
						[{size, {620, 440}}]),
	Panel = wxPanel:new(Frame),
	MainSizer = wxBoxSizer:new(?wxVERTICAL),
	PeerSizer = wxBoxSizer:new(?wxHORIZONTAL),
	PeerCtrl = wxTextCtrl:new(Panel, ?wxID_ANY, [{value, ""}, 
							{style, ?wxTE_PROCESS_ENTER}]),
	ConnectButton = wxButton:new(Panel, ?ID_CONNECT, [{label, "Connect"}]),
	DisconnectButton = wxButton:new(Panel, ?ID_DISCONNECT, [{label, "Disconnect"}]),
	Log = wxTextCtrl:new(Panel, ?wxID_ANY, [{value, ""}, 
							{style, ?wxTE_MULTILINE bor ?wxTE_READONLY}]),
	InputSizer = wxBoxSizer:new(?wxHORIZONTAL),
	Input = wxTextCtrl:new(Panel, ?wxID_ANY, [{value, ""},
						    {style, ?wxTE_PROCESS_ENTER}]),
	SendButton = wxButton:new(Panel, ?ID_SEND, [{label, "Send"}]),
	wxWindow:disable(Input),
	wxWindow:disable(SendButton),

	wxSizer:add(PeerSizer, PeerCtrl,
				[{proportion, 1}, {flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(PeerSizer, ConnectButton,
				[{flag, ?wxALL}, {border, 4}]),
	wxSizer:add(PeerSizer, DisconnectButton,
				[{flag, ?wxALL}, {border, 4}]),
	wxSizer:add(MainSizer, PeerSizer,
				[{flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(MainSizer, Log,
				[{proportion, 1}, {flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(InputSizer, Input,
				[{proportion, 1}, {flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxSizer:add(InputSizer, SendButton,
				[{flag, ?wxALL}, {border, 4}]),
	wxSizer:add(MainSizer, InputSizer,
				[{flag, ?wxEXPAND bor ?wxALL}, {border, 4}]),
	wxPanel:setSizer(Panel, MainSizer),
	wxFrame:connect(Frame, close_window),
	wxButton:connect(ConnectButton, command_button_clicked),
	wxButton:connect(DisconnectButton, command_button_clicked),
	wxButton:connect(SendButton, command_button_clicked),
	wxTextCtrl:connect(PeerCtrl, command_text_enter),
	wxTextCtrl:connect(Input, command_text_enter),
	wxFrame:show(Frame),
	append_line(Log, io_lib:format("Your node: ~p~n", [node()])),
	append_line(Log, "You can only connect to users that entered the same cookie as you.\n"),
	loop(Frame, PeerCtrl, Log, Input, SendButton, [], Username).

%% Main loop for handling user interactions and messages in the chat application.
%% This will always recursively call itself after receiving a message or user input,
%% unless said message is closing the window, in which case it will stop erl entirely.
loop(Frame, PeerCtrl, Log, Input, SendButton, PeerNodes, Username) ->
	receive
		#wx{id = ?ID_CONNECT,
			event = #wxCommand{type = command_button_clicked}} ->
			NewPeers = connect_peer(PeerCtrl, Log, PeerNodes),
			case NewPeers of
				[] -> ok;
				_ ->
					wxWindow:enable(Input),
					wxWindow:enable(SendButton)
			end,
			loop(Frame, PeerCtrl, Log, Input, SendButton, NewPeers, Username);
		#wx{id = ?ID_DISCONNECT,
			event = #wxCommand{type = command_button_clicked}} ->
			case PeerNodes of
				[] -> append_line(Log, "You are not connected to any nodes.\n");
				_ ->
					wxWindow:disable(Input),
					wxWindow:disable(SendButton),
					lists:foreach(fun(PeerNode) ->
									  {?SERVER, PeerNode} ! {peer_disconnected, node()}
								  end, PeerNodes),
					append_line(Log, "Disconnected from the network.\n")
			end,
			loop(Frame, PeerCtrl, Log, Input, SendButton, [], Username);
		#wx{id = ?ID_SEND,
			event = #wxCommand{type = command_button_clicked}} ->
			loop(Frame, PeerCtrl, Log, Input, SendButton,
				 send_message(PeerNodes, Input, Log, Username), Username);
		#wx{obj = PeerCtrl, event = #wxCommand{type = command_text_enter}} ->
			NewPeers = connect_peer(PeerCtrl, Log, PeerNodes),
			case NewPeers of
				[] -> ok;
				_ ->
					wxWindow:enable(Input),
					wxWindow:enable(SendButton)
			end,
			loop(Frame, PeerCtrl, Log, Input, SendButton, NewPeers, Username);
		#wx{obj = Input, event = #wxCommand{type = command_text_enter}} ->
			loop(Frame, PeerCtrl, Log, Input, SendButton,
				 send_message(PeerNodes, Input, Log, Username), Username);
		#wx{event = #wxClose{}} ->
			%% Send out a disconnect message to all connected peers before closing the application
			lists:foreach(fun(PeerNode) ->
					{?SERVER, PeerNode} ! {peer_disconnected, node()}
				end, PeerNodes),
			wxFrame:destroy(Frame),
			wx:destroy(),
			init:stop();
		{chat_message, FromNode, FromUsername, Text} ->
			append_line(Log, io_lib:format("~ts (~ts): ~ts~n", [FromUsername, FromNode, Text])),
			loop(Frame, PeerCtrl, Log, Input, SendButton, PeerNodes, Username);
		{peer_connected, FromNode} ->
			wxWindow:enable(Input),
			wxWindow:enable(SendButton),
			append_line(Log, io_lib:format("Connected to ~p.~n", [FromNode])),
			NewPeers = add_peer(FromNode, PeerNodes),
			lists:foreach(fun(ConnectedNode) ->
							  case ConnectedNode =/= FromNode
								       andalso not lists:member(ConnectedNode, [FromNode]) of
								  true ->
									  {?SERVER, ConnectedNode} ! {peer_connected_silent, FromNode},
									  {?SERVER, FromNode} ! {peer_connected_silent, ConnectedNode};
								  false -> ok
							  end
						  end, PeerNodes),
			loop(Frame, PeerCtrl, Log, Input, SendButton, NewPeers, Username);
		{peer_connected_silent, PeerNode} ->
			NewPeers = add_peer(PeerNode, PeerNodes),
			append_line(Log, io_lib:format("Connected to ~p, via another node.~n", [PeerNode])),
			loop(Frame, PeerCtrl, Log, Input, SendButton, NewPeers, Username);
		{peer_disconnected, PeerNode} ->
			append_line(Log, io_lib:format("~p disconnected from the network.~n", [PeerNode])),
			NewPeers = PeerNodes -- [PeerNode],
			case NewPeers of
				[] ->
					wxWindow:disable(Input),
					wxWindow:disable(SendButton);
				_ -> ok
			end,
			loop(Frame, PeerCtrl, Log, Input, SendButton, NewPeers, Username);
		hotswap -> 
			%% Calls the latest version of the loop function, allowing for the code to be hot swapped
			?MODULE:loop(Frame, PeerCtrl, Log, Input, SendButton, PeerNodes, Username);
		_Other ->
			loop(Frame, PeerCtrl, Log, Input, SendButton, PeerNodes, Username)
	end.

%% Connects to a peer node from the user input. If successful, it also
%% will attempt to connect said node to all other nodes that the user is already 
%% connected to. This also occurs in reverse, as can be seen in the loop function.
%% This ensures all users in a given network are always connected to each other and can communicate.
connect_peer(PeerCtrl, Log, PeerNodes) ->
	PeerText = string:trim(wxTextCtrl:getValue(PeerCtrl)),
	case PeerText of
		[] ->
			append_line(Log, "Enter a peer node name first.\n"),
			PeerNodes;
		_ ->
			try list_to_atom(PeerText) of
				PeerNode ->
					case PeerNode =:= node() of
						true ->
							append_line(Log, "You cannot connect to yourself.\n"),
							wxTextCtrl:clear(PeerCtrl),
							PeerNodes;
						false ->
							case lists:member(PeerNode, PeerNodes) of
								true ->
									append_line(Log,
											io_lib:format("Already connected to ~p.~n", [PeerNode])),
									PeerNodes;
								false ->
									case net_adm:ping(PeerNode) of
										pong ->
											{?SERVER, PeerNode} ! {peer_connected, node()},
											lists:foreach(fun(ConnectedNode) ->
													case ConnectedNode =/= PeerNode
														andalso not lists:member(ConnectedNode, PeerNodes) of
														true ->
															{?SERVER, PeerNode} ! {peer_connected_silent, ConnectedNode},
															{?SERVER, ConnectedNode} ! {peer_connected_silent, PeerNode};
														false -> ok
													end
												end, PeerNodes),
											wxTextCtrl:clear(PeerCtrl),
											append_line(Log,
															io_lib:format("Connected to ~p.~n", [PeerNode])),
											add_peer(PeerNode, PeerNodes);
										pang ->
											append_line(Log,
															io_lib:format("Could not reach ~p.~n", [PeerNode])),
											PeerNodes
									end
							end
					end
			catch
				_:_ ->
					append_line(Log, "Invalid peer node name.\n"),
					PeerNodes
			end
	end.

%% Adds a peer node to the list of connected peers if it's not already present.
add_peer(PeerNode, PeerNodes) ->
	case lists:member(PeerNode, PeerNodes) of
		true -> PeerNodes;
		false -> PeerNodes ++ [PeerNode]
	end.

%% Sends a chat message to all connected peer nodes and appends the message to the local log.
send_message(PeerNodes, Input, Log, Username) ->
	Text = string:trim(wxTextCtrl:getValue(Input)),
	Self = node(),
	case Text of
		[] -> PeerNodes;
		_ ->
			lists:foreach(fun(PeerNode) ->
							  {?SERVER, PeerNode} ! {chat_message, Self, Username, Text}
					  end, PeerNodes),
			append_line(Log, io_lib:format("~ts (~ts): ~ts~n", [Username, Self, Text])),
			wxTextCtrl:setValue(Input, ""),
			PeerNodes
	end.

%% Appends a line of text to the log control in the GUI, ensuring that 
%% the text is flattened into a single string.
append_line(Control, Text) ->
	wxTextCtrl:appendText(Control, lists:flatten(Text)).
