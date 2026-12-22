# One file per alias, named after it, in alias/ next to this file.
for alias_file in $NIXSTART_SHARED/zsh/alias/*(N); do
  source "$alias_file"
done
unset alias_file
