#!/bin/sh
# Plays the agent in tests/e2e/test_e2e.lua, as the skill tells an agent to:
# starts a review, waits for each batch, and runs the commands the batch file
# prints. It changes the code for the first comment of the first batch and
# replies to that one only; when the batch comes back, it answers the rest,
# runs status, and waits again until the review is finished.
#
# Run in the repository under review, as: agent.sh <tool> <log>. Everything it
# runs prints into the log; the test reads it there.
tool=$1 log=$2
exec >>"$log" 2>&1

out=$("$tool" start) || { printf '%s\n' "$out"; echo UNEXPECTED; exit 1; }
printf '%s\n' "$out"
next=$(printf '%s\n' "$out" | sed -n 's/^NEXT //p')
# The rest runs from another folder, as an agent's shell may have moved on:
# each command must name the review and the repository by itself.
top=$PWD
cd / || { echo UNEXPECTED; exit 1; }

# Runs the reply example of the batch file $1 with its blanks filled: the
# comment $2, the verdict $3, the --file and --at options $4 (none when
# empty), and the text $5.
reply() {
  example=$(sed -n '/^```sh$/,/^```$/{/^```/d;p;}' "$1")
  if [ -n "$4" ]; then
    example=$(printf '%s\n' "$example" | sed "s|--file <path you changed> --at <path>:<first>-<last>|$4|")
  else
    example=$(printf '%s\n' "$example" | sed "s|--file <path you changed> --at <path>:<first>-<last> ||")
  fi
  example=$(printf '%s\n' "$example" |
    sed -e "s|<id>|$2|" -e "s|<verdict>|$3|" -e "s|^What you did, or the answer\.\$|$5|")
  sh -c "$example"
}

while :; do
  res=$(eval "$next --timeout 20")
  printf '%s\n' "$res"
  file=$(printf '%s\n' "$res" | sed -n 's/^FILE //p')
  ids=$(printf '%s\n' "$res" | sed -n 's/^COMMENTS //p')
  case $res in
    'EVENT batch'*AGAIN*)
      for id in $ids; do
        reply "$file" "$id" answered '' 'Line 4 sets d.' || { echo UNEXPECTED; exit 1; }
      done
      # Every comment has a reply now: the batch file's status line.
      sh -c "$(sed -n 's/^    \(.* status .*\)$/\1/p' "$file")" || { echo UNEXPECTED; exit 1; }
      ;;
    'EVENT batch'*)
      # Written whole: sed -i takes other arguments on macOS.
      printf 'local a = 1\nlocal bee = 2\nlocal c = 3\nlocal d = 4\n' >"$top/a.lua"
      printf "b = 'agent'\n" >"$top/b.lua"
      reply "$file" "${ids%% *}" fixed '--file a.lua --file b.lua --at a.lua:2' 'Renamed b to bee.' ||
        { echo UNEXPECTED; exit 1; }
      ;;
    'EVENT finish'*)
      # With a final comment, the file quotes it; the test reads it back.
      if [ -n "$file" ]; then
        sed -n 's/^> /FINAL /p' "$file"
      fi
      echo DONE
      exit 0
      ;;
    *)
      echo UNEXPECTED
      exit 1
      ;;
  esac
done
