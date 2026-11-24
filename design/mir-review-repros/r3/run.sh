#!/bin/sh
# run.sh <file.auk> [compiler]: run with the leak check and a timeout
A=${2:-/Users/nate/auk/.claude/worktrees/agent-ac252de8a236444ca/target/bin/auk}
AUK_LEAK_CHECK=1 perl -e 'alarm 20; exec @ARGV' "$A" run "$1" 2>&1 | head -${3:-30}
