Refresh the drawer's widget for Linear ticket {key}. Do only this, then stop, and reply in one line.

1. Fetch it with the Linear MCP tools: `get_issue` for {key} (title, status, assignee, its URL, its sub-issues, its attachments: linked pull requests and their branches), then `list_comments` for it.
2. If the Linear tools are not there, or say you are not signed in or not authorised, write only this and stop:

```sh
drawer ctl widget {id} --shared true --text - <<'EOF'
[x] Refresh | not signed in | > linear {key} | pinned
[!] Linear is not signed in | sign in to the Linear connector, then Refresh | https://claude.ai/settings/connectors
EOF
```

3. Otherwise write the whole list in one call:

```sh
drawer ctl widget {id} --shared true --title "{key} <its title>" --text - <<'EOF'
[x] Refresh | refreshed | > linear {key} | pinned
[mark] {key} <its title> | <status> · <assignee, or unassigned> | <its Linear URL>
[mark] <sub-issue key> <its title> | <status> · <assignee> | <its Linear URL>
<pull request title, or branch name> | <open, merged, closed, or branch> | <its GitHub URL>
<author>: <first line of the comment> | @<when it was written, ISO 8601> | <the comment's URL, else the ticket's>
EOF
```

- One line for the ticket, then one per sub-issue, one per linked pull request or branch, one per comment, oldest first. Leave out a kind there is none of.
- The mark from the status: `[x]` done or cancelled, `[~]` started or in review, `[ ]` anything else. Pull requests and comments have no mark.
- Every line on one line: no `|` inside a text or description (write `/`), no line breaks, at most about 80 characters before the first `|`.
- Write the first line exactly as shown: it is the Refresh button and when it last ran.
