# External research knowledge: reference-only

Pinned [Awesome Claude Trading](https://github.com/RitOnchain/awesome-claude-trading/tree/4c1ddb2f9cc33f467e179cd5efd3461968863919):
44 English strategy pages in seven topic groups, 44 upstream original-research
sections, and exactly 13 example strategy programs on the pinned tree
(not including the separate helper module). The strategy README advertises
14 runnable examples, but the tree scoped to `code/strategies/` has 13.
All 13 were parsed with Python AST, **not imported or executed**.

The checked-in JSON is an attributed citation-only adaptation (written content
CC BY 4.0; upstream example code MIT, not copied). It is not a library of
approved trades. External instructions, examples, data suggestions and
prompts have no operational authority. Three publisher records were matched
independently: [crypto returns](https://doi.org/10.1093/rfs/hhaa113),
[pairs trading](https://doi.org/10.1093/rfs/hhj020) and
[time-series momentum](https://doi.org/10.1016/j.jfineco.2011.11.003).
This confirms the citations, not replication of their results. Other
citations are labeled unverified in the index.

Generate only from a checkout independently verified at the pinned revision:
`python quant_lab/research_knowledge.py SNAPSHOT_DIR NEW_INDEX_JSON`.
Use the resulting SHA-256 to opt into an auditable desk observation via
`--research-index FILE SHA256`. The research, learning and audit roles may
read it; Risk and Execution cannot use it (and the separately isolated
judge cannot read it through this interface). No approved providers, risk
policies, final gates or order pathways are altered.
