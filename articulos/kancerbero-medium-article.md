# Kancerbero, three Wolves at the Gate for macOS

### Why I built Kancerbero, a native macOS monitor that shows which process is talking to the network — and lets me say no.

There is a particular kind of unease that comes from a fan spinning up on a quiet laptop. The machine is warm, something is clearly working, and Activity Monitor offers a number: 38% CPU, 12 MB/s of network traffic. What it does not offer is a name.

That was the question I kept asking my Mac: "what are you doing, and who are you doing it with?"

Not in the abstract. I wanted the specific process, the specific connection, the specific remote address. I wanted to know whether the upload was a backup, a browser tab, a sync client, or something I had installed months ago and forgotten. And once I knew, I wanted to be able to stop it.

For a long time I assumed the tool existed and I simply had not found it. I tried a lot of them. Non-members can continue reading here.

## The tools I used before

Activity Monitor is the obvious first stop. It is good at CPU and memory, and its Network tab gives a clean graph of total traffic. But the graph is aggregate. It tells you the machine is busy; it does not tell you who is making it busy.

`nettop` came closest. It is Apple's own command-line network monitor, and it can show traffic per process, per socket, with rates. I used it for years. But it lives in a terminal, its columns are terse, sorting and filtering mean remembering flags, and it gives you a snapshot of the present with no history you can read at a glance. When something spikes, you are already late.

`lsof -I` answers a different question: which sockets are open right now. It is wonderful for finding the process holding a port, and I still use it. It does not show rates, it needs `sudo` to see other users' processes, and reading a wall of open connections is not the same as watching traffic move.

`netstat -anv` lists connections, states and counters. Useful, exhaustive, and about as far from a legible answer as a table can get. `tcpdump` goes one level deeper: actual packets. Wireshark turns those packets into something you can study. Both are superb for investigating a specific problem and both are far too low-level for the everyday question "why is my Mac uploading right now?"

On Linux I had used `nethogs` and `iftop`, and `ss` for sockets. `nethogs` groups bandwidth by process, which is exactly the right idea, but it is a terminal tool on a different operating system.

There were also another apps do the blocking job well. But I wanted something broader than an alert dialog, and I wanted to understand the whole machine, not only the connections that were being blocked.

So the gap was clear. Nothing gave me one native window with the process, the connection, the destination, the rate and the history together, in a form I could read in two seconds. I decided to build that window.

## Starting with the network

Kancerbero began as a viewer. The first version did one thing: show every process with a network presence, its open connections and its traffic, updating live.

I built it in Swift and SwiftUI because I wanted a Mac app, not a web page in a frame. It reads per-process network accounting from macOS itself, the same kind of data `nettop` uses, and combines it with socket and connection information from the system. There is no packet capture and no interception in the basic view. The app simply asks macOS what it already knows and arranges the answer.

![Kancerbero showing process and active connections for last 10s](images/kancerbero-networking.png)

*Kancerbero showing process and active connections for last 10s*

That first version already answered my original question. I could sort processes by download rate, open one and see its connections, filter by protocol or TCP state, and watch a mirrored graph of upload and download over the last couple of minutes. It was the window I had been missing.

But a monitor is a passive thing. The moment I could see a connection I did not recognize, the next question was inevitable: can I block it?

## The feature that changed the project

### The network filter…

macOS has a framework called Network Extension. It is the supported way for an app to participate in the system's networking: VPNs, DNS proxies, content filters. A content filter is exactly what it sounds like.

The system extension sees a flow before it leaves the machine and asks the app for a verdict.

That became Kancerbero's filter. Every new connection from a watched process produces a decision: allow once, allow and remember, deny, or deny and remember. Rules can apply to an app, or to an app and a specific destination.

You can also flip the whole thing into "block all new connections" mode and approve traffic as it appears.

![Kancerbero blocking all new connections](images/kancerbero-blocking.png)

*Kancerbero blocking all new connections*

This is where Kancerbero stopped being a nicer `nettop`. It became a tool I could act with: see the flow, decide, and have the decision remembered.

![Kancerbero asking to deny or allow the connection](images/kancerbero-allow-deny.png)

*Kancerbero asking to deny or allow the connection*

The important design choice is that the filter fails closed. If the app cannot answer, the connection is denied. A monitor that silently allows everything when it is not running would be worse than no monitor at all. The fail-closed rule also means the filter has to be fast and never hang on the interface, so decisions time out instead of freezing the system.

![Filtering rules for silent decision-making](images/kancerbero-filter-rules.png)

*Filtering rules for silent decision-making*

### The DNS proxy…

The same framework made a second feature possible: A DNS proxy can observe the queries the system relays, so Kancerbero shows a DNS tab with the process, the question, the answer, the latency and the response code. Query names stay in memory only; they are never written to disk or to a log.

![Kancerbero DNS tab showing captured queries](images/kancerbero-dns.png)

There are honest limits. The system extension needs a notarized build, macOS 15.6 or later, and your explicit approval in System Settings. It is the kind of permission macOS should ask for. But once it is on, the network stops being a black box.

The name fits, by the way. Kancerbero is a play on Cerberus, the guardian at the gates. Its three wolves watch the network, the disks and the processes. The filter is the part that actually growls.

## Then it kept growing

Once the network was visible, the same question kept pointing at other resources. The app grew one card at a time, each one added because I wanted the answer in the same window instead of a different tool.

**CPU and GPU.** Per-core load and temperature, package temperature, load averages, task and thread counts, and a process table that also shows GPU usage and GPU time. This is the view that finally explains the spinning fan.

![Kancerbero CPU and GPU view with per-core load and process table](images/kancerbero-cpu.png)

**Memory.** Memory pressure with history, the composition of memory (app, wired, compressed, cached, free), swap, and the processes actually responsible. Activity Monitor shows memory pressure; Kancerbero shows what is causing it.

![Kancerbero memory pressure, composition and processes](images/kancerbero-memory.png)

**Energy.** Battery state, a twelve-hour charge graph, per-process watts, wake-ups, and whether an app is preventing sleep. This is the view for a laptop that dies too early.

![Kancerbero battery, energy and wake-ups view](images/kancerbero-energy.png)

**Disk.** The APFS hierarchy with a treemap and a capacity rail, plus a folder analyzer with a radial map and a list of the largest files. The question here is simple and universal: where did my free space go?

![Kancerbero disk statistics and activity](images/kancerbero-disk-statistics.png)

![Kancerbero APFS volumes and disk hierarchy](images/kancerbero-disk-volumes.png)

**Daemons.** Every launchd agent and daemon, including runtime jobs, with filters for type, scope, origin and state. You can inspect a plist, its program, arguments and environment, and start, stop, load or disable it without opening Terminal. This one taught me how much of macOS runs in the background that I had never seen.

![Kancerbero launchd services, agents and daemons](images/kancerbero-daemons.png)

**Applications.** Installed apps, widgets and plugins, together with their containers, caches and leftovers, so you can review what an app really owns before removing it.

![Kancerbero installed applications, widgets and plugins](images/kancerbero-applications.png)

**Dock icons.** The Dock icon can become a live graph: CPU, memory pressure, network, disk, GPU, energy, and a few more styles. It is the smallest feature in the app and the one I use most, because it answers the question without opening anything.

![Kancerbero Dock icons showing power, GPU, disk, CPU and network graphs](images/kancerbero-dock-icons.png)

Around all of this sit the smaller conveniences that make a tool pleasant: keyboard shortcuts for every section, collapsible cards, sortable and resizable tables, and a status bar that explains what the numbers mean.

## The rules I kept

A few principles shaped the project more than any feature.

It had to be native. No embedded browser, no Electron, no dependency on someone else's rendering engine.

It had to be private. No accounts, no analytics, no telemetry, no cloud. Everything is computed on the Mac and kept in memory. The only outbound request, apart from reverse-DNS lookups you can enable yourself, is the signed update check. Logs never include endpoints, IP addresses or DNS queries.

Root had to be optional. In local mode the app sees your own processes and sockets. An optional signed background helper extends that to every user and every system service. You choose.

And it had to be inspectable. Kancerbero is open source under Apache 2.0, with its architecture.

## What it looks like in daily use

I open Kancerbero most mornings, usually before I open anything else. The first glance is the Networking view: which processes have connections, which ones are moving traffic, and whether anything unusual is talking to the outside world. The graph makes a spike obvious in a way a table does not.

When I install a new app, I watch the filter. The first time the app tries to connect, I get a decision to make. I approve what makes sense, deny what does not, and the rule is remembered. Over time the list of rules becomes a small map of what I have deliberately allowed on this machine.

When the laptop feels slow, I check CPU and memory pressure. When the battery drains, I check energy. When disk space disappears, I open the analyzer. When something starts on its own after login, I look at the daemons list. The Dock icon sits there in between, quietly drawing the last few minutes of CPU or network traffic.

The point is not that I look at every number. The point is that the answer is one window away, and that I no longer have to guess.

## Why I still think it was worth building

The original motivation was almost petty: I wanted to know which process was using my network, and I wanted a simple way to block it. That question turned out to be a door. Behind it were the other questions a computer owner asks constantly — what is using my CPU, my memory, my battery, my disk, my startup — and they all had the same shape.

Kancerbero is the tool I wanted and could not find. It is not the only way to answer these questions, and for deep packet work I still reach for Wireshark. But for the everyday version of the question, the one that arrives with a warm laptop and a spinning fan, it is the window I open first.

If you have asked your Mac the same question, it is free to try. Kancerbero runs on macOS 14 or later on Apple silicon, the network filter needs macOS 15.6 or later, and it is open source. You can download it from [kayros.uno](https://kayros.uno) or follow the code on [GitHub](https://github.com/kayrosuno/kancerbero).

The gates are yours. It helps to know who is standing at them.
