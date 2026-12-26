# The dashboard "Orbs" in OpenLIT, over the view in openlit-usage.sql. Each is a widget.
let
  from = "FROM orbs_usage WHERE time >= parseDateTimeBestEffort('{{filter.timeLimit.start}}') AND time <= parseDateTimeBestEffort('{{filter.timeLimit.end}}')";
  color = "#F36C06";
  stat = title: value: properties: {
    inherit title;
    type = "STAT_CARD";
    query = "SELECT ${value} AS value ${from}";
    properties = {
      value = "0.value";
      inherit color;
    }
    // properties;
    w = 1;
    h = 1;
  };
  bars = title: by: value: {
    inherit title;
    type = "BAR_CHART";
    query = "SELECT ${by} AS name, ${value} AS value ${from} GROUP BY name ORDER BY value DESC LIMIT 15";
    properties = {
      xAxis = "name";
      yAxis = "value";
      inherit color;
    };
    w = 2;
    h = 2;
  };
  days = title: value: {
    inherit title;
    type = "AREA_CHART";
    query = "SELECT formatDateTime(toStartOfHour(time), '%Y/%m/%d %R') AS request_time, ${value} AS value ${from} GROUP BY request_time ORDER BY request_time";
    properties = {
      xAxis = "request_time";
      yAxes = [
        {
          key = "value";
          inherit color;
        }
      ];
    };
    w = 2;
    h = 2;
  };
  tokens = "toFloat64(sum(tokens_in + tokens_out))";
  cost = "round(sum(cost), 2)";
  # x and y in the grid of four columns
  widgets = [
    (
      stat "Cost" cost { prefix = "$"; }
      // {
        x = 0;
        y = 0;
      }
    )
    (
      stat "Tokens in" "toFloat64(sum(tokens_in))" { }
      // {
        x = 1;
        y = 0;
      }
    )
    (
      stat "Tokens out" "toFloat64(sum(tokens_out))" { }
      // {
        x = 2;
        y = 0;
      }
    )
    (
      stat "Orbs" "toFloat64(uniq(orb))" { }
      // {
        x = 3;
        y = 0;
      }
    )
    (
      days "Cost by hour" cost
      // {
        x = 0;
        y = 1;
      }
    )
    (
      days "Tokens by hour" tokens
      // {
        x = 2;
        y = 1;
      }
    )
    (
      bars "Cost by orb" "orb" cost
      // {
        x = 0;
        y = 3;
      }
    )
    (
      bars "Tokens by orb" "orb" tokens
      // {
        x = 2;
        y = 3;
      }
    )
    (
      bars "Tokens by agent" "agent" tokens
      // {
        x = 0;
        y = 5;
      }
    )
    (
      bars "Tokens by model" "model" tokens
      // {
        x = 2;
        y = 5;
      }
    )
  ];
  id = w: "${toString w.x}-${toString w.y}";
in
{
  title = "Orbs";
  description = "What the agents in all orbs use. Codex sends no cost.";
  isPinned = true;
  isMainDashboard = false;
  tags = "[]";
  widgets = builtins.listToAttrs (
    map (w: {
      name = id w;
      value = {
        id = id w;
        description = "";
        inherit (w) title type properties;
        config = { inherit (w) query; };
      };
    }) widgets
  );
  layouts.lg = map (widget: {
    i = id widget;
    inherit (widget)
      x
      y
      w
      h
      ;
  }) widgets;
}
