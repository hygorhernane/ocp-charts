#!/bin/bash
# Asks the example data a question that needs every worker: which customers bought most?
. /scripts/ask.sh; started
r=$(ask "SELECT c.name, count(*), round(sum(o.totalprice)) FROM tpch.sf1.orders o JOIN tpch.sf1.customer c ON c.custkey = o.custkey GROUP BY c.name ORDER BY 3 DESC, 1 LIMIT 3") || { echo "FAILED: the question about the example data"; exit 1; }
echo "The three best customers in 1.5 million made-up orders:"; echo "$r"
