# The backends and the shop_route subroutine for every app edge-sync read, the longest prefix first.
map(select((.name | type == "string" and test("^[a-z][a-z0-9-]{1,40}$"))
    and (.prefix | type == "string" and test("^/[a-z][a-z0-9-]{0,40}/$"))
    and (.origin.host | type == "string" and test("^[a-z][a-z0-9-]{0,62}$"))
    and (.origin.port | type == "number")))
| sort_by(.name) as $apps
| (["# Written by edge-sync from the platform team register; edge-sync replaces this file.", ""]
   + ($apps | map("backend app_\(.name | gsub("-"; "_")) {\n    .host = \"\(.origin.host)\";\n    .port = \"\(.origin.port)\";\n}\n"))
   + ["sub shop_route {"]
   + ($apps | sort_by([-(.prefix | length), .prefix]) | to_entries
      | map("    \(if .key == 0 then "if" else "} elsif" end) (req.url ~ \"^\(.value.prefix)\") {\n        set req.backend_hint = app_\(.value.name | gsub("-"; "_"));"))
   + (if ($apps | length) > 0
      then ["    } else {", "        return (synth(404, \"No app serves this URL\"));", "    }"]
      else ["    return (synth(404, \"No app serves this URL\"));"] end)
   + ["}"])
| join("\n")
