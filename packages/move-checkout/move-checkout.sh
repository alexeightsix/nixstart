# Moves this repository from ~/nixstart to ~/dev/nixstart, once, and leaves a link at the old
# place. A rename, so whatever runs from the old place goes on. It deletes nothing.
old=$HOME/nixstart
new=$HOME/dev/nixstart

if [[ -L $old || ! -d $old ]]; then exit 0; fi # moved already, or never here
if [[ $new -ef $old ]]; then exit 0; fi # a link the other way round works too
if [[ -e $new || -L $new ]]; then
  echo "nixstart: both $old and $new exist, so nothing is moved. $new is the one in use." >&2
  exit 0
fi

mkdir -p "$HOME/dev"
# --no-copy: on another disk it fails, instead of copying and deleting.
mv --no-copy --no-target-directory "$old" "$new"
ln -s dev/nixstart "$old" || { mv --no-copy --no-target-directory "$new" "$old"; exit 1; }
echo "nixstart: moved $old to $new"
