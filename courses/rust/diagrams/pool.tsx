import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the Book's thread pool of the A thread pool lesson: main sends jobs through the channel, four workers share its Receiver behind Arc<Mutex<…>> */
export function ThreadPoolFlow({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 600"
      label="The Book's ThreadPool with four workers. At the top, the main thread loops over listener.incoming() and calls pool.execute with a closure for each connection. execute boxes the closure as a Job, a Box<dyn FnOnce() + Send + 'static>, and sends it through the pool's Sender into the channel, where the jobs wait in the order they were sent. Below, the channel's one Receiver, inside Arc<Mutex<…>>: every worker holds an Arc of it, and the Mutex lets one worker at a time call recv. At the bottom, the four workers, each a thread looping on: lock the Mutex, recv a job, run it. Two workers are running jobs, one holds the lock and waits in recv for the next job, and one waits for the lock. With let job = receiver.lock().unwrap().recv().unwrap();, the lock is released at the end of that statement, before job() runs. With while let, it is held through job(), and the other workers wait for the lock instead of a job. However many connections come in, no more than four jobs run at once; the rest wait in the channel."
      caption={caption}
    >
      <Text x={140} y={22} bold size={14}>
        the main thread
      </Text>
      <Text x={460} y={22} bold size={14}>
        the ThreadPool
      </Text>
      <Text x={820} y={22} bold size={14}>
        the channel
      </Text>
      <Box x={20} y={44} w={240} h={64} r={4} tone="strong" label="main" sub="listener.incoming()" mono />
      <Arrow
        points={[
          [260, 76],
          [318, 76],
        ]}
        tone="strong"
        label="execute(f)"
        labelAt={[289, 62]}
      />
      <Box x={320} y={44} w={280} h={64} r={4} tone="plain" label="sender: Sender<Job>" sub="send(Box::new(f))" mono />
      <Arrow
        points={[
          [600, 76],
          [678, 76],
        ]}
        label="a Job"
        labelAt={[639, 62]}
      />
      <Box x={680} y={44} w={280} h={64} r={4} tone="plain" label="Job  Job  Job …" sub="waiting, in the order sent" mono />
      <Text x={20} y={140} anchor="start" muted>
        A Job is Box&lt;dyn FnOnce() + Send + 'static&gt;: any closure execute gets, one type for the channel.
      </Text>
      <Arrow
        points={[
          [820, 108],
          [820, 206],
          [692, 206],
        ]}
        label="recv"
        labelAt={[846, 160]}
      />
      <Box x={290} y={174} w={400} h={64} r={4} tone="warning" label="Arc<Mutex<Receiver<Job>>>" sub="one Receiver, one worker at a time" mono />
      <Arrow
        points={[
          [490, 238],
          [490, 290],
          [130, 290],
          [130, 326],
        ]}
      />
      <Arrow
        points={[
          [490, 238],
          [490, 290],
          [370, 290],
          [370, 326],
        ]}
      />
      <Arrow
        points={[
          [490, 238],
          [490, 290],
          [610, 290],
          [610, 326],
        ]}
      />
      <Arrow
        points={[
          [490, 238],
          [490, 290],
          [850, 290],
          [850, 326],
        ]}
      />
      <Text x={500} y={276} anchor="start" muted>
        Arc::clone for each worker
      </Text>
      <Box x={20} y={328} w={220} h={120} r={6} tone="plain" dashed align="top" label="Worker 0" mono />
      <Box x={36} y={364} w={188} h={64} r={4} tone="success" label="job()" sub="lock released" />
      <Box x={260} y={328} w={220} h={120} r={6} tone="plain" dashed align="top" label="Worker 1" mono />
      <Box x={276} y={364} w={188} h={64} r={4} tone="success" label="job()" sub="lock released" />
      <Box x={500} y={328} w={220} h={120} r={6} tone="plain" dashed align="top" label="Worker 2" mono />
      <Box x={516} y={364} w={188} h={64} r={4} tone="warning" label="recv()" sub="holds the lock" />
      <Box x={740} y={328} w={220} h={120} r={6} tone="plain" dashed align="top" label="Worker 3" mono />
      <Box x={756} y={364} w={188} h={64} r={4} tone="muted" label="lock()" sub="waits for the lock" />
      <Text x={20} y={496} anchor="start" muted>
        Each worker loops: lock the Mutex, recv a job, run it.
      </Text>
      <Text x={20} y={520} anchor="start" muted>
        let job = receiver.lock().unwrap().recv().unwrap(); releases the lock at the end of the statement, before job().
      </Text>
      <Text x={20} y={544} anchor="start" muted>
        while let holds it through job(): the other workers wait for the lock, not for a job.
      </Text>
      <Text x={20} y={568} anchor="start" muted>
        No more than four jobs run at once, however many connections come in; the rest wait in the channel.
      </Text>
    </Figure>
  )
}
