import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one thread's stack: its state as the label, and its Arc, the pointer at the right end */
function ThreadStack({ y, h, label, guard }: { y: number; h: number; label: string; guard?: boolean }) {
  return (
    <g>
      <Box x={20} y={y} w={360} h={h} tone="plain" dashed label={label} align="top" />
      <Box x={170} y={y + 34} w={160} h={34} r={4} tone="plain" label="counter: Arc" mono />
      <Box x={330} y={y + 34} w={34} h={34} r={4} tone="accent" label="•" mono />
      {guard && (
        <g>
          <Box x={170} y={y + 78} w={160} h={34} r={4} tone="strong" label="num: MutexGuard" mono />
          <Box x={330} y={y + 78} w={34} h={34} r={4} tone="accent" label="•" mono />
        </g>
      )}
    </g>
  )
}

/** Arc<Mutex<i32>> shared by main and three threads: four Arcs to one allocation, and the lock held by one thread */
export function ArcMutex({ caption }: { caption?: string }) {
  const rows = [
    { y: 44, label: "main: waiting in join()" },
    { y: 136, label: "thread 1: blocked in lock()" },
    { y: 228, label: "thread 2: blocked in lock()" },
  ]
  // where each Arc's pointer is, the last one thread 3's
  const arcs = [95, 187, 279, 371]
  return (
    <Figure
      viewBox="0 0 980 530"
      label="Main and three threads each hold an Arc, counter, pointing to the same allocation on the heap. The allocation holds the strong count, 4, one per Arc, the weak count, 1, and the Mutex: its lock, locked with threads waiting, its poison flag, false, and the data, an i32 that is 0. Thread 3 holds the lock: its MutexGuard, num, points to the data inside the Mutex. Threads 1 and 2 are blocked in lock() until the guard is dropped, and main is waiting in join()."
      caption={caption}
    >
      <Text x={200} y={22} bold size={14}>
        Each thread's stack
      </Text>
      <Text x={715} y={22} bold size={14}>
        The heap
      </Text>
      {rows.map((r) => (
        <ThreadStack key={r.y} y={r.y} h={80} label={r.label} />
      ))}
      <ThreadStack y={320} h={124} label="thread 3: holds the lock" guard />
      <Box x={470} y={140} w={490} h={190} tone="plain" dashed label="one allocation: the counts, then the Mutex" align="top" />
      <Text x={522} y={222} mono size={12} muted>
        strong
      </Text>
      <Text x={592} y={222} mono size={12} muted>
        weak
      </Text>
      <Box x={490} y={236} w={64} h={44} r={4} tone="warning" label="4" mono />
      <Box x={560} y={236} w={64} h={44} r={4} tone="muted" label="1" mono />
      <Box x={640} y={182} w={310} h={110} tone="accent" dashed label="Mutex<i32>" mono align="top" />
      <Text x={711} y={222} mono size={12} muted>
        lock
      </Text>
      <Text x={808} y={222} mono size={12} muted>
        poison
      </Text>
      <Text x={892} y={222} mono size={12} muted>
        data
      </Text>
      <Box x={652} y={236} w={118} h={44} r={4} tone="warning" label="locked" sub="with waiters" />
      <Box x={776} y={236} w={64} h={44} r={4} tone="muted" label="false" mono />
      <Box x={846} y={236} w={92} h={44} r={4} tone="plain" label="0" mono />
      {arcs.map((y) => (
        <Arrow
          key={y}
          points={[
            [364, y],
            [430, y],
            [430, 258],
            [488, 258],
          ]}
        />
      ))}
      <Arrow
        points={[
          [364, 415],
          [892, 415],
          [892, 282],
        ]}
        tone="strong"
        label="*num is the i32"
        labelAt={[640, 403]}
      />
      <Text x={20} y={474} anchor="start" muted>
        Arc::clone copies the pointer and adds 1 to strong, atomically. Dropping an Arc takes 1 off, and the last one frees the allocation.
      </Text>
      <Text x={20} y={496} anchor="start" muted>
        lock() hands a MutexGuard to one thread at a time. The others block in lock() until the guard is dropped, which unlocks.
      </Text>
      <Text x={20} y={518} anchor="start" muted>
        The guard derefs to the i32 inside, so *num += 1 changes the one shared value.
      </Text>
    </Figure>
  )
}

/** a release store in one thread, and the acquire load in another that reads it */
export function ReleaseAcquire({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 450"
      label="Two threads, with time going down. Thread A stores 42 in DATA with Relaxed, then stores true in READY with Release. Later, thread B loads READY with Acquire and gets true, then loads DATA with Relaxed and gets 42, never 0. The Release store synchronizes with the Acquire load that reads it, so everything thread A did before the release is visible to thread B after the acquire. With Relaxed on READY there is no such link, and B can see READY true and still load DATA's old 0."
      caption={caption}
    >
      <Text x={260} y={22} bold size={14}>
        thread A, the writer
      </Text>
      <Text x={740} y={22} bold size={14}>
        thread B, the reader
      </Text>
      <Arrow
        points={[
          [22, 50],
          [22, 330],
        ]}
        label="time"
        labelAt={[22, 344]}
      />
      <Box x={50} y={44} w={420} h={150} tone="success" dashed label="everything A did before the release…" align="top" />
      <Box x={60} y={74} w={400} h={44} r={4} tone="plain" label="DATA.store(42, Relaxed)" mono />
      <Box x={60} y={134} w={400} h={50} r={4} tone="strong" label="READY.store(true, Release)" sub="a release" mono />
      <Box x={530} y={194} w={420} h={150} tone="success" dashed label="…thread B sees after the acquire" align="top" />
      <Box x={540} y={224} w={400} h={50} r={4} tone="strong" label="READY.load(Acquire)" sub="an acquire: it returns true" mono />
      <Box x={540} y={284} w={400} h={50} r={4} tone="plain" label="DATA.load(Relaxed)" sub="returns 42, never 0" mono />
      <Arrow
        points={[
          [460, 159],
          [500, 159],
          [500, 249],
          [538, 249],
        ]}
        tone="success"
        label="synchronizes with"
        labelAt={[430, 224]}
      />
      <Text x={20} y={386} anchor="start" muted>
        With Relaxed on READY there is no such link: B can see READY true and still load DATA's old 0.
      </Text>
      <Text x={20} y={408} anchor="start" muted>
        A Mutex works the same way. Unlocking is a release, and the next lock is an acquire,
      </Text>
      <Text x={20} y={430} anchor="start" muted>
        so what one thread wrote while it held the lock, the next thread to lock it sees.
      </Text>
    </Figure>
  )
}
