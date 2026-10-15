import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the multi-thread runtime of the Hello, Tokio lesson: the main thread in block_on, the global queue, two workers with local queues, stealing, and the drivers */
export function TokioRuntime({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 620"
      label="The multi-thread runtime that #[tokio::main] starts. On the left, the thread main runs block_on with the async main; it isn't a worker. A task it spawns with tokio::spawn goes into the runtime's global queue. On the right, two worker threads, both named tokio-rt-worker. Each polls one task at a time and has a local queue of up to 256 tasks, which it takes from first. When its local queue is empty it takes from the global queue, and when both are empty it steals half of another worker's local queue. Below the global queue, the I/O and time drivers, turned on by enable_all: a socket that becomes ready or a timer that is due wakes its task, which goes back into a queue. The worker count is one per CPU the process may use, unless TOKIO_WORKER_THREADS or worker_threads sets it. A current_thread runtime has no workers: every task is polled on main, inside block_on."
      caption={caption}
    >
      <Text x={130} y={22} bold size={14}>
        the main thread
      </Text>
      <Text x={460} y={22} bold size={14}>
        the runtime
      </Text>
      <Text x={785} y={22} bold size={14}>
        the worker threads
      </Text>
      <Box x={20} y={44} w={220} h={64} r={4} tone="strong" label="main" sub="block_on(the async main)" mono />
      <Arrow
        points={[
          [240, 76],
          [338, 76],
        ]}
        tone="strong"
        label="tokio::spawn"
        labelAt={[289, 62]}
      />
      <Text x={20} y={144} anchor="start" muted>
        The async main is polled here, in block_on.
      </Text>
      <Text x={20} y={166} anchor="start" muted>
        It isn't a worker: the tasks it spawns
      </Text>
      <Text x={20} y={188} anchor="start" muted>
        go to the global queue, and the
      </Text>
      <Text x={20} y={210} anchor="start" muted>
        workers poll them.
      </Text>
      <Box x={340} y={44} w={240} h={64} r={4} tone="plain" label="the global queue" sub="tasks from outside the workers" />
      <Arrow
        points={[
          [580, 76],
          [638, 76],
        ]}
        label="take"
        labelAt={[609, 62]}
      />
      <Arrow
        points={[
          [460, 108],
          [460, 330],
          [638, 330],
        ]}
        label="take"
        labelAt={[549, 316]}
      />
      <Box x={640} y={44} w={290} h={190} r={6} tone="plain" dashed align="top" label="tokio-rt-worker" mono />
      <Box x={660} y={80} w={250} h={44} r={4} tone="success" label="polls one task at a time" />
      <Box x={660} y={140} w={250} h={64} r={4} tone="plain" label="its local queue" sub="up to 256 tasks, taken from first" />
      <Box x={640} y={270} w={290} h={190} r={6} tone="plain" dashed align="top" label="tokio-rt-worker" mono />
      <Box x={660} y={306} w={250} h={44} r={4} tone="success" label="polls one task at a time" />
      <Box x={660} y={366} w={250} h={64} r={4} tone="muted" label="its local queue: empty" sub="next: the global queue, then steal" />
      <Arrow
        points={[
          [910, 172],
          [954, 172],
          [954, 398],
          [912, 398],
        ]}
        tone="strong"
        label="steal half"
        labelAt={[940, 252]}
      />
      <Box x={340} y={400} w={240} h={64} r={4} tone="warning" label="the I/O and time drivers" sub="turned on by enable_all()" />
      <Text x={460} y={490} muted>
        A ready socket or a due timer wakes its task,
      </Text>
      <Text x={460} y={512} muted>
        which goes back into a queue.
      </Text>
      <Text x={20} y={560} anchor="start" muted>
        #[tokio::main] starts one worker per CPU the process may use, unless TOKIO_WORKER_THREADS or worker_threads = N says otherwise.
      </Text>
      <Text x={20} y={584} anchor="start" muted>
        A worker takes from its local queue first, then from the global queue, then steals half of another worker's local queue.
      </Text>
      <Text x={20} y={608} anchor="start" muted>
        flavor = "current_thread" starts no workers: every task is polled on main, inside block_on.
      </Text>
    </Figure>
  )
}
