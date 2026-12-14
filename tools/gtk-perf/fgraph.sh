#!/bin/sh
# fgraph.sh DEPTH FUNCS... : function_graph of the given syscalls during 'gnome-calculator --version' on cpu4 (root)
T=/sys/kernel/tracing; depth=$1; shift
echo 0 > $T/tracing_on; echo nop > $T/current_tracer; echo > $T/trace; echo 32768 > $T/buffer_size_kb
echo "$*" > $T/set_graph_function; echo $depth > $T/max_graph_depth
echo function_graph > $T/current_tracer; echo 1 > $T/options/function-fork; echo funcgraph-proc > $T/trace_options 2>/dev/null
sh -c "echo \$\$ > $T/set_ftrace_pid; echo 1 > $T/tracing_on; exec taskset -c 4 setpriv --reuid=1000 --regid=1000 --init-groups gnome-calculator --version" > /dev/null 2>&1
echo 0 > $T/tracing_on
cat $T/trace > /tmp/fgraph.txt
echo nop > $T/current_tracer; echo > $T/set_graph_function; echo > $T/set_ftrace_pid; echo 0 > $T/max_graph_depth; echo 0 > $T/options/function-fork
