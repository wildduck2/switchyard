import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** what a sqlx pool lends out: a connection for one statement, a connection for a whole transaction, and the one a stray &pool reaches for */
export function PoolConnections({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 520"
      label="A sqlx pool with three connections, and what each caller gets. On the left, three callers. Task A runs one statement with execute(&pool) and is lent connection 0 for as long as that statement takes, after which it goes straight back. Task B calls pool.begin(), which takes connection 1 out of the pool and keeps it until commit or rollback: every statement on &mut *tx goes down that one connection, inside its BEGIN. Below, the same task B runs a statement with execute(&pool) while its transaction is still open: the pool lends it connection 2, a different connection, which knows nothing about the BEGIN, so that statement is outside the transaction and stays even when the transaction rolls back. On the right, the database file, which takes one writer at a time. A fourth caller arriving while all three connections are lent waits until one comes back."
      caption={caption}
    >
      <Text x={145} y={22} bold size={14}>
        the callers
      </Text>
      <Text x={490} y={22} bold size={14}>
        the pool
      </Text>
      <Text x={835} y={22} bold size={14}>
        the database
      </Text>
      <Box x={330} y={44} w={320} h={330} r={6} tone="plain" dashed align="top" label="SqlitePool" sub="max_connections(3)" mono />
      <Box x={350} y={100} w={280} h={64} r={4} tone="success" label="connection 0" sub="lent for one statement" mono />
      <Box x={350} y={184} w={280} h={64} r={4} tone="warning" label="connection 1" sub="held until commit" mono />
      <Box x={350} y={268} w={280} h={64} r={4} tone="plain" label="connection 2" sub="idle, free to lend" mono />
      <Text x={490} y={352} muted>
        a fourth caller waits for one to come back
      </Text>
      <Box x={20} y={100} w={250} h={64} r={4} tone="strong" label="task A" sub="execute(&pool)" mono />
      <Box x={20} y={184} w={250} h={64} r={4} tone="accent" label="task B" sub="begin() … commit()" mono />
      <Box x={20} y={268} w={250} h={64} r={4} tone="muted" dashed label="task B, still open" sub="execute(&pool)" mono />
      <Arrow
        points={[
          [270, 132],
          [350, 132],
        ]}
        tone="strong"
        label="&pool"
        labelAt={[310, 118]}
      />
      <Arrow
        points={[
          [270, 216],
          [350, 216],
        ]}
        tone="strong"
        label="&mut *tx"
        labelAt={[310, 202]}
      />
      <Arrow
        points={[
          [270, 300],
          [350, 300],
        ]}
        tone="danger"
        dashed
        label="&pool again"
        labelAt={[310, 286]}
      />
      <Box x={710} y={100} w={250} h={232} r={6} tone="plain" label="store.db" sub="one writer at a time" mono />
      <Arrow
        points={[
          [630, 132],
          [710, 132],
        ]}
        label="one statement"
        labelAt={[670, 118]}
      />
      <Arrow
        points={[
          [630, 216],
          [710, 216],
        ]}
        tone="strong"
        label="BEGIN … COMMIT"
        labelAt={[670, 202]}
      />
      <Arrow
        points={[
          [630, 300],
          [710, 300],
        ]}
        tone="danger"
        dashed
        label="outside it"
        labelAt={[670, 286]}
      />
      <Text x={20} y={404} anchor="start" muted>
        Cloning the pool gives you the same pool. A query borrows a connection out of it and gives it back when the statement ends.
      </Text>
      <Text x={20} y={428} anchor="start" muted>
        begin() takes one out for the whole transaction; commit gives it back, and so does dropping it, after rolling the work back.
      </Text>
      <Text x={20} y={452} anchor="start" muted>
        Inside an open transaction, &pool means another connection — its statements are outside the BEGIN and survive the rollback.
      </Text>
      <Text x={20} y={476} anchor="start" muted>
        On SQLite that stray statement is also a second writer, waiting out its busy timeout for the transaction it came from.
      </Text>
    </Figure>
  )
}
