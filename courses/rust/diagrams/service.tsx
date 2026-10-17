import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one request through the service: the layers it passes, the handler, the filter, the bound statement, and every answer it can leave by */
export function RequestPath({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 700"
      label="One request through the service, from the socket to the database and back. At the top, a client sends GET /events with where=level = error and bytes > 700. The request enters a stack of two layers: first the trace layer, which opens a span holding the method, the path and the version, and second the timeout layer, which starts a five-second deadline. Then the router matches the path and the method and calls the list handler. The handler hands the filter text to the filter module, which lexes it, parses it into a tree, and turns the tree into a clause: level = ? AND bytes > ?, with the two values beside it, the text error and the number 700. The store takes that clause, wraps it in AssertSqlSafe, binds the values one at a time and the limit last, and sends it to SQLite. The rows come back, become JSON, and leave as a 200. Four other exits are drawn down the right-hand side: a filter that does not parse leaves as a 400 carrying a message and the filter with carets under it, without the database being asked anything; an id with no row leaves as a 404; a database error is logged with its detail and leaves as a 500 saying only that the service could not answer; and a request still unanswered after five seconds leaves as a 408 with the handler's future dropped. Every one of those exits passes back out through the trace layer, which writes a line with the latency and the status."
      caption={caption}
    >
      <Text x={20} y={28} anchor="start" bold size={14}>
        one request, in at the top and out at the bottom
      </Text>
      <Box
        x={20}
        y={40}
        w={620}
        h={56}
        r={6}
        tone="strong"
        label="GET /events?where=level = error and bytes > 700"
        sub="a client on the loopback address"
        mono
      />
      <Arrow
        points={[
          [330, 96],
          [330, 128],
        ]}
        tone="strong"
      />
      <Box x={20} y={128} w={620} h={60} r={4} tone="accent" label="TraceLayer" sub="opens the span: method, uri, version" mono />
      <Arrow
        points={[
          [330, 188],
          [330, 216],
        ]}
      />
      <Box x={20} y={216} w={620} h={60} r={4} tone="accent" label="TimeoutLayer" sub="five seconds, from here" mono />
      <Arrow
        points={[
          [330, 276],
          [330, 304],
        ]}
      />
      <Box x={20} y={304} w={620} h={60} r={4} tone="plain" label="Router" sub="the path and the method pick a handler" mono />
      <Arrow
        points={[
          [330, 364],
          [330, 392],
        ]}
      />
      <Box x={20} y={392} w={620} h={60} r={4} tone="plain" label="list(State(app), Query(q))" sub="the handler, with the pool and the query" mono />
      <Arrow
        points={[
          [330, 452],
          [330, 480],
        ]}
        label="where=…"
        labelAt={[398, 468]}
      />
      <Box x={20} y={480} w={620} h={60} r={4} tone="plain" label="filter: lex → parse → to_sql" sub="level = ? AND bytes > ?   +   [error, 700]" mono />
      <Arrow
        points={[
          [330, 540],
          [330, 568],
        ]}
        label="the clause, and the values apart from it"
        labelAt={[500, 557]}
      />
      <Box x={20} y={568} w={620} h={60} r={4} tone="success" label="store::search" sub="AssertSqlSafe(sql), then bind, bind, bind" mono />
      <Arrow
        points={[
          [330, 628],
          [330, 656],
        ]}
        tone="success"
      />
      <Box x={20} y={656} w={620} h={36} r={4} tone="plain" label="SQLite  →  the rows  →  JSON  →  200" mono />
      <Text x={960} y={28} anchor="end" bold size={14}>
        the other ways out
      </Text>
      <Box x={672} y={128} w={288} h={60} r={4} tone="danger" label="408" sub="deadline passed, future dropped" mono />
      <Box x={672} y={304} w={288} h={60} r={4} tone="danger" label="404 / 405" sub="no route, or not that method" mono />
      <Box x={672} y={392} w={288} h={60} r={4} tone="danger" label="400 / 415 / 422" sub="the extractors, before the handler" mono />
      <Box x={672} y={480} w={288} h={60} r={4} tone="danger" label="400 + detail" sub="the filter, with carets under it" mono />
      <Box x={672} y={568} w={288} h={60} r={4} tone="danger" label="500" sub="logged in full, answered in one sentence" mono />
      <Arrow
        points={[
          [640, 158],
          [672, 158],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [640, 334],
          [672, 334],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [640, 422],
          [672, 422],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [640, 510],
          [672, 510],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [640, 598],
          [672, 598],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [816, 128],
          [816, 100],
          [330, 100],
        ]}
        tone="danger"
        dashed
        label="every answer leaves through the span: latency and status"
        labelAt={[700, 88]}
      />
    </Figure>
  )
}

/** the four refusals Json answers with, before the handler runs */
const REFUSALS: [string, string][] = [
  ["415", "no content-type: application/json"],
  ["400", "the content type was right, the bytes are not JSON"],
  ["422", "good JSON, missing a field the type requires"],
  ["422", "good JSON, a field of the wrong type"],
]

/** which extractors may be arguments in any order, which one has to be last, and how each refuses */
export function ExtractorOrder({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 600"
      label="How a handler's arguments are filled from one request, and which of them has to come last. At the top, the request: a method, a path with an id in it, a query string, headers, and a body. Below it, the extractors that read the parts of a request — Path for the segments, Query for everything after the question mark, HeaderMap for the headers, State for what the router was built with. Any number of those may be arguments, in any order, because reading a part does not consume it. Then the one that consumes the body, Json: the body can only be read once, so it has to be the last argument of the handler. Below that, the four ways Json refuses a request before the handler ever runs: 415 Unsupported Media Type when there is no content-type of application/json, because the extractor checks the header before it reads a byte; 400 Bad Request when the content type was right and the bytes are not JSON, with the column the parse gave up at; 422 Unprocessable Entity when it is good JSON and the type requires a field that is missing; and 422 again when a field has the wrong type, with serde naming the field, what it found and what it wanted. A query string has only one failure, 400, because it is not a document that can be well-formed and wrong, and a parameter the type does not mention is ignored, which is what makes adding one to a client safe. At the bottom, what happens when the body extractor is not last: the handler stops being a handler, and the error is an unsatisfied Handler trait bound that does not say which argument is wrong — until the macros feature is on and the debug_handler attribute names the argument and the rule in one line."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        one request, taken apart
      </Text>
      <Box
        x={20}
        y={40}
        w={940}
        h={56}
        r={6}
        tone="strong"
        label="POST /p/7?limit=2&amp;tag=rust"
        sub="a method, a path, a query string, headers, and a body"
        mono
      />
      <Arrow
        points={[
          [490, 96],
          [490, 118],
        ]}
        tone="strong"
      />
      {["Path<u32>", "Query<List>", "HeaderMap", "State<App>"].map((name, i) => (
        <Box key={name} x={20 + i * 242} y={118} w={230} h={72} r={4} tone="accent" label={name} sub="a part: any number, any order" mono />
      ))}
      <Arrow
        points={[
          [490, 190],
          [490, 212],
        ]}
      />
      <Box
        x={20}
        y={212}
        w={940}
        h={72}
        r={6}
        tone="success"
        label="Json<NewPaste>"
        sub="consumes the body — so it is the last argument, and there is only one of it"
        mono
      />
      <Text x={20} y={316} anchor="start" bold size={14}>
        and the four ways it refuses, before the handler runs
      </Text>
      {REFUSALS.map(([status, why], i) => (
        <Box key={`${status}-${why}`} x={20 + i * 242} y={334} w={230} h={86} r={4} tone="danger" label={status} sub={why} mono />
      ))}
      <Box x={20} y={442} w={460} h={70} r={4} tone="warning" label="a query string has one failure: 400" sub="it cannot be well-formed and wrong" mono />
      <Box
        x={500}
        y={442}
        w={460}
        h={70}
        r={4}
        tone="muted"
        label="a parameter the type does not mention is ignored"
        sub="which is what makes adding one to a client safe"
      />
      <Box
        x={20}
        y={530}
        w={940}
        h={62}
        r={6}
        tone="danger"
        label="Json first: the trait bound Handler<_, _> is not satisfied"
        sub='with features = ["macros"], #[axum::debug_handler] names the argument and the rule'
        mono
      />
    </Figure>
  )
}
