# What of CS2023 this course covers

Every topic in the Software Development Fundamentals (SDF) knowledge area of *Computer Science Curricula 2023*
(ACM/IEEE-CS/AAAI, Body of Knowledge pp.167-172), and the Algorithmic Foundations (AL) topics a first course
needs (pp.26-29), goes to the lessons that teach it, or says why the course leaves it out. Topics are quoted as the
report words them. All SDF topics are CS Core.

## SDF-Fundamentals

| Topic | Lessons |
| --- | --- |
| Basic concepts such as variables, primitive data types, expressions, and their evaluation | `values-and-types/*`, `how-computers-store-data/*`, `variables-and-state/naming-values`, `expressions-and-operators/*` |
| How imperative programs work: state and state transitions on execution of statements, flow of control | `variables-and-state/tracing-a-program`, `functions/the-call-stack`, `what-programming-is/what-a-program-is` |
| Basic constructs such as assignment statements, conditional and iterative statements, basic I/O | `variables-and-state/changing-a-value`, `decisions/*`, `repetition/*`, `values-and-types/printing-values`, `input-and-output/reading-the-keyboard` |
| Key modularity constructs such as functions (and methods and classes) and related concepts like parameter passing, scope, abstraction, data encapsulation | `functions/*`, `structs/methods`, `structs/associated-functions`, `organizing-code/modules` |
| Input and output using files and APIs | `input-and-output/*`, `organizing-code/using-a-crate` (an API through a library; web APIs are out of scope, the sandbox has no network for checks) |
| Structured data types: sequences, associative containers, others (sets, tuples), and when and how to use them | `lists/*`, `maps-and-sets/*`, `structs/tuples`, `enums-and-options/*`, `maps-and-sets/choosing-a-collection` |
| Libraries and frameworks provided by the language | `searching-and-sorting/sorting-with-the-standard-library`, `organizing-code/using-a-crate`, `maps-and-sets/looking-up-by-key` |
| Recursion | `recursion/*` |
| Dealing with runtime errors in programs | `errors-and-debugging/panics-and-backtraces`, `enums-and-options/option-instead-of-null`, `errors-as-values/*` |
| Basic concepts of programming errors, testing, and debugging | `errors-and-debugging/*`, `testing/*` |
| Documenting/commenting code at the program and module level | `organizing-code/documenting-code`, `functions/defining-functions` |
| Develop a security mindset | `errors-as-values/validating-input`, `lists/indexing-and-bounds`, `expressions-and-operators/when-a-number-does-not-fit` |

## SDF-Data-Structures

| Topic | Lessons |
| --- | --- |
| Standard abstract data types such as lists, stacks, queues, sets, and maps/dictionaries, including operations on them | `lists/*`, `data-structures/stacks`, `data-structures/queues`, `maps-and-sets/sets`, `maps-and-sets/looking-up-by-key` |
| Selecting and using appropriate data structures | `maps-and-sets/choosing-a-collection`, `efficiency/choosing-by-cost` |
| Performance implications of choice of data structure(s) | `efficiency/what-collections-cost`, `maps-and-sets/how-a-hash-map-works` |
| Strings and string processing | `text/*` |

## SDF-Algorithms

| Topic | Lessons |
| --- | --- |
| Concept of algorithm and notion of algorithm efficiency | `what-programming-is/what-a-program-is`, `efficiency/counting-steps`, `efficiency/big-o` |
| Some common algorithms (sorting, searching, tree traversal, graph traversal) | `searching-and-sorting/*`, `data-structures/binary-search-trees`, `data-structures/searching-a-graph` |
| Impact of algorithms on time-space efficiency of programs | `efficiency/*` |

## SDF-Practices

| Topic | Lessons |
| --- | --- |
| Basic testing, including test case design | `testing/*` |
| Use of a general-purpose IDE, including its debugger | `what-programming-is/your-sandbox`, `errors-and-debugging/the-debugger` |
| Programming style that improves readability | `variables-and-state/naming-values`, `organizing-code/rustfmt-and-clippy`, `functions/breaking-a-program-into-functions` |
| Specifying functionality of a module in a natural language | `problem-solving/the-design-recipe`, `organizing-code/documenting-code`, `capstone/the-spec` |

## SDF-SEP

| Topic | Lessons |
| --- | --- |
| Intellectual property rights of programmers for programs they develop | `organizing-code/code-other-people-wrote` |
| Plagiarism and academic integrity | `organizing-code/code-other-people-wrote` |
| Responsibility and liability of programmers regarding code they develop for solutions | `organizing-code/code-other-people-wrote`, `capstone/finishing-touches` |
| Basic professional work ethics of programmers | `organizing-code/code-other-people-wrote` |

## AL-Foundational (CS Core)

| Topic | Lessons or exclusion |
| --- | --- |
| Abstract Data Type and operations on an ADT; dictionary operations (insert, delete, find) | `maps-and-sets/looking-up-by-key`, `data-structures/stacks` |
| Arrays; numeric vs non-numeric, character strings; single vs multidimensional | `lists/arrays`, `how-computers-store-data/characters-as-numbers`, `text/utf-8` |
| Records/Structs/Tuples and Objects | `structs/*` |
| Linked lists; single vs double, linear vs circular | `data-structures/linked-lists` |
| Stacks | `data-structures/stacks` |
| Queues and deques; heap-based priority queue | `data-structures/queues`, `data-structures/priority-queues` |
| Hash tables/maps; collision resolution and complexity | `maps-and-sets/how-a-hash-map-works` |
| Graphs; adjacency list vs matrix | `data-structures/graphs` |
| Trees; binary, n-ary and search trees; balanced | `data-structures/binary-search-trees` (balance explained, not built) |
| Sets | `maps-and-sets/sets` |
| Search algorithms: O(n) linear, O(log₂ n) binary, depth/breadth-first tree search | `searching-and-sorting/linear-search`, `searching-and-sorting/binary-search`, `data-structures/searching-a-graph` |
| Sorting algorithms (stable, unstable): O(n²) insertion, selection; O(n log n) merge | `searching-and-sorting/*` |
| Graph algorithms: shortest path, minimal spanning tree | `data-structures/searching-a-graph` (shortest path by hops with breadth-first search); weighted shortest paths and spanning trees are out of scope: an algorithms course, after this one |

## AL-Strategies (CS Core)

| Topic | Lessons or exclusion |
| --- | --- |
| Brute force | `searching-and-sorting/linear-search`, `searching-and-sorting/selection-sort` |
| Decrease-and-conquer | `searching-and-sorting/insertion-sort`, `searching-and-sorting/binary-search` |
| Divide-and-conquer | `searching-and-sorting/merge-sort` |
| Greedy, transform-and-conquer, dynamic programming | out of scope: named in `efficiency/choosing-by-cost` with one example each, taught in an algorithms course |
| Space vs time tradeoffs | `maps-and-sets/how-a-hash-map-works`, `efficiency/what-collections-cost` |
| Handling exponential growth | `efficiency/common-growth-rates` (why it is out of reach); heuristics and backtracking are out of scope |
| Iteration vs recursion | `recursion/recursion-or-a-loop` |

## AL-Complexity (CS Core)

| Topic | Lessons or exclusion |
| --- | --- |
| Best, average, and worst-case performance | `efficiency/counting-steps` |
| Empirical and relative (order of growth) measurements | `efficiency/measuring-time`, `efficiency/big-o` |
| Input size and primitive operations | `efficiency/counting-steps` |
| Time and space efficiency | `efficiency/what-collections-cost` |
| Big-O (Big-Omega and Big-Theta named, not used) | `efficiency/big-o` |
| Complexity classes O(1) to O(n!) with examples | `efficiency/common-growth-rates` |
| Empirical measurements of performance | `efficiency/measuring-time` |
| Tractability, P, NP, NP-complete, reductions | out of scope: a theory course; `efficiency/common-growth-rates` names the idea in one paragraph |
| Time and space tradeoffs | `efficiency/choosing-by-cost` |
