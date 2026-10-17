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
