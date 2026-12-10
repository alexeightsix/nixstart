open() {
  i3-msg -t get_tree \
    | jq -e 'any(.. | objects; .window_properties?.class? == "herdr-app")' > /dev/null
}

if ! open; then
  herdr-app &
  for _ in $(seq 50); do
    open && herdr-app status > /dev/null 2>&1 && break
    sleep 0.2
  done
fi

herdr-app "do" space.new > /dev/null
i3-msg -q '[class="herdr-app"] focus'
