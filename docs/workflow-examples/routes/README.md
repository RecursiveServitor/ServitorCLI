# Choose a route search method

Run `prove -v tests/route-search.t` from the ServitorCLI checkout. The [test](../../../tests/route-search.t) copies the scripts, the [map](network.json) and the formatter's unchanged [CLI helper](../improvement/Project.pm) into a temporary directory. It submits five briefs and drives the controller to idle after each. No repository, model account or external service is needed in the temporary project.

The [project](setup) has two ordinary workflows. A journey produces a trip and ends with the declared outcome `arrived`. A survey subscribes to `project.quiescent`, records advice and ends with `recorded`. The [executor](routes) owns the meaning of both artifacts.

## What counts as evidence?

The map defines two departure points, H and P, and a destination G. The first two trips both start at H. The survey records that P is missing and runs no comparison. Once P appears, the survey trials each method once per distinct origin. It stops testing a method at the first incorrect route.

[Search.pm](Search.pm) records every node removed from the frontier, including the goal. The checker verifies each edge and the reported sum. It independently computes the minimum cost by Bellman–Ford relaxation. A different path with the same minimum cost is acceptable. The fixture uses positive directed weights, reachable destinations and consistent estimates for A*.

| Method | From H | From P | Result |
| --- | ---: | ---: | --- |
| Dijkstra | 7 visits | 6 visits | Costs 4 and 3 |
| A* | 4 visits | 4 visits | Costs 4 and 3 |
| Greedy | 2 visits | Stopped | Cost 12 instead of 4 |

The fourth brief explicitly supplies the advice ref in its JSON input. A* visits four nodes on the H trip and the checker verifies the output again. On the fifth brief the same advice accompanies a changed map. The project falls back to Dijkstra and starts coverage on that map. The old advice and its source trips remain readable. The test harness chooses to pass the ref. No project configuration is rewritten.

## What transferred?

| Public interface | Project use |
| --- | --- |
| `project brief` and `executor context` | Read a JSON string containing an origin and optional advice ref. |
| `executor put` and `executor get` | Store the map, trips and recommendation as ordinary bytes. |
| `project snapshot --ref` and `executor trace` | Read result tuples at the assigned snapshot and check the exact producing transition by sequence. |
| `project subscriptions` and declared terminal outcomes | Find each survey and verify that its own result does not trigger a loop. |

The registry still uses [ProjectWorkflows](../../../lib/ProjectWorkflows.pm), which calls TelosInterview helpers to install definitions and start instances. The example uses explicit transition requirements. It needs no interview, delivery role, Git publication, reflection operation, M5 scoring or effect adapter. The formatter's editor and operator preference logic remain specific to that project.

## Limits observed

The five surveys still read 1, 2, 3, 4 and 5 trip facts. With [report reuse](../observation-cost.md), the observer checks new trips against their traces and reuses matching origin records from its prior report. The fourth survey skips all five trial searches. The changed map forces a new comparison from scratch when coverage returns. Fewer node visits describe search work alone.

The scripts are trusted and run serially. The survey reads the current map and filters evidence by map digest. Advice is a hint, and a matching digest alone says nothing about who made it or which version of the search code ran. The example keeps code fixed. A failed independent check stops the journey. This is a demonstration of composition with scripted executors and a small network.
