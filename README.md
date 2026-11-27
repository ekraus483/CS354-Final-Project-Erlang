# CS354 Final Project - Erlang

This is a simple, distributed P2P instant messaging app coded in Erlang with a GUI.

## Description

The "Creative Name for An Instant Messaging App" is a light weight instant messaging app coded in Erlang. It allows for messaging between various users, who are identified both by a node name and a set username. Username is selected on start up, as well as a cookie, which serves as a authentication password for user connections. Users may only connect if the same cookie is input on startup. If that is true, all you need is to enter the node of another user (which will always be posted at the top of the message log on start up) in order to connect. Group chats are supported by default: connecting to one node will connect you to any other nodes that they are connected to, and messages are always sent to every node in the network.

## Getting Started

### Dependencies

* Erlang/OTP 29 (earlier versions might work but don't trust it)

### Executing program

* The code can be compiled to a beam file with the following command:
```
erlc main.erl
```
* From the beam file, the application is ran with:
```
erl -s main
```

## Authors

* Ethan Kraus
* Github Copilot
