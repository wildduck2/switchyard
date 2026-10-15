import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the Delay future of the Future trait lesson: a poll that returns Pending, the wake from the timer thread, and the poll that returns Ready */
export function PollAndWake({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 560"
      label="Three lanes, with time going down: the runtime, the task's future, Delay, and a timer thread. The runtime polls the task for the first time. Delay stores a clone of the waker from the Context where the thread can reach it, starts the timer thread, and returns Poll::Pending at once. The task sleeps: the runtime doesn't poll it again. The thread sleeps for 200ms, then sets done and calls wake on the stored waker. That puts the task back in the runtime's queue, and the runtime polls it a second time. Delay sees done and returns Poll::Ready, so the .await gives its value. poll never blocks: the thread does the waiting."
      caption={caption}
    >
      <Text x={160} y={22} bold size={14}>
        the runtime
      </Text>
      <Text x={490} y={22} bold size={14}>
        the task's future: Delay
      </Text>
      <Text x={820} y={22} bold size={14}>
        the timer thread
      </Text>
      <Box x={40} y={44} w={240} h={56} r={4} tone="strong" label="poll(cx)" sub="the first poll" mono />
      <Arrow
        points={[
          [280, 72],
          [358, 72],
        ]}
      />
      <Box x={360} y={44} w={260} h={56} r={4} tone="plain" label="waker = cx.waker().clone()" sub="kept where the thread can reach it" mono />
      <Arrow
        points={[
          [620, 72],
          [698, 72],
        ]}
        label="spawn"
        labelAt={[659, 58]}
      />
      <Box x={700} y={44} w={240} h={56} r={4} tone="plain" label="thread::sleep(200ms)" sub="the waiting happens here" mono />
      <Box x={360} y={130} w={260} h={44} r={4} tone="warning" label="return Poll::Pending" mono />
      <Arrow
        points={[
          [360, 152],
          [282, 152],
        ]}
        label="Pending"
        labelAt={[321, 138]}
      />
      <Box x={40} y={124} w={240} h={56} r={4} tone="muted" label="the task sleeps" sub="not polled again until woken" />
      <Text x={490} y={222} muted>
        … 200ms later …
      </Text>
      <Box x={700} y={250} w={240} h={56} r={4} tone="success" label="done = true" sub="waker.wake()" mono />
      <Arrow
        points={[
          [700, 278],
          [282, 278],
        ]}
        tone="success"
        label="wake()"
        labelAt={[490, 264]}
      />
      <Box x={40} y={250} w={240} h={56} r={4} tone="success" label="the task is woken" sub="queued to be polled again" />
      <Box x={40} y={340} w={240} h={56} r={4} tone="strong" label="poll(cx)" sub="the second poll" mono />
      <Arrow
        points={[
          [280, 368],
          [358, 368],
        ]}
      />
      <Box x={360} y={340} w={260} h={56} r={4} tone="success" label="done is true" sub="return Poll::Ready(())" mono />
      <Arrow
        points={[
          [490, 396],
          [490, 448],
          [282, 448],
        ]}
        tone="success"
        label="Ready(())"
        labelAt={[386, 434]}
      />
      <Box x={40} y={426} w={240} h={44} r={4} tone="plain" label=".await gives ()" mono />
      <Text x={20} y={508} anchor="start" muted>
        poll returns at once both times. The thread does the waiting, and a waker can be called from any thread.
      </Text>
      <Text x={20} y={532} anchor="start" muted>
        Without the stored waker and the wake(), the runtime would never poll the task again.
      </Text>
    </Figure>
  )
}

/** the async fn greet of the Future trait lesson, next to the enum state machine written by hand */
export function AsyncStateMachine({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 470"
      label="On the left, the async fn greet: it prints hello, awaits a YieldOnce, prints goodbye and returns name.len(). On the right, the same as an enum with a variant for each place it can be. Greet::Start holds name, before the first poll. The first poll prints hello, makes the YieldOnce and moves to Greet::Waiting, which holds name and the YieldOnce, step: the state at the one .await. While step is pending, poll returns Pending and the state stays Waiting. When step is ready, the next poll prints goodbye, returns Ready(6) and moves to Greet::Done, where another poll panics. name lives across the .await, so it is stored in Waiting."
      caption={caption}
    >
      <Text x={240} y={22} bold size={14}>
        the async fn
      </Text>
      <Text x={690} y={22} bold size={14}>
        the state machine, by hand
      </Text>
      <Box x={20} y={44} w={440} h={196} tone="plain" dashed />
      <Text x={40} y={76} anchor="start" mono size={13}>
        {"async fn greet(name: String) -> usize {"}
      </Text>
      <Text x={68} y={104} anchor="start" mono size={13}>
        {'println!("hello, {name}");'}
      </Text>
      <Box x={56} y={118} w={300} h={32} r={4} tone="warning" />
      <Text x={68} y={134} anchor="start" mono size={13}>
        YieldOnce(false).await;
      </Text>
      <Text x={68} y={164} anchor="start" mono size={13}>
        {'println!("goodbye, {name}");'}
      </Text>
      <Text x={68} y={192} anchor="start" mono size={13}>
        name.len()
      </Text>
      <Text x={40} y={220} anchor="start" mono size={13}>
        {"}"}
      </Text>
      <Arrow
        points={[
          [356, 134],
          [500, 134],
          [500, 212],
          [538, 212],
        ]}
        dashed
        label="the one .await"
        labelAt={[430, 120]}
      />
      <Box x={540} y={44} w={300} h={56} r={4} tone="plain" label="Greet::Start { name }" sub="made, not polled yet" mono />
      <Arrow
        points={[
          [690, 100],
          [690, 182],
        ]}
        tone="strong"
        label="poll: prints hello, makes step"
        labelAt={[690, 141]}
      />
      <Box x={540} y={184} w={300} h={56} r={4} tone="warning" label="Greet::Waiting { name, step }" sub="stopped at the .await" mono />
      <Arrow
        points={[
          [840, 200],
          [884, 200],
          [884, 226],
          [842, 226],
        ]}
        label="step Pending: stays Waiting"
        labelAt={[850, 262]}
      />
      <Arrow
        points={[
          [690, 240],
          [690, 330],
        ]}
        tone="success"
        label="poll: step Ready, prints goodbye, Ready(6)"
        labelAt={[690, 296]}
      />
      <Box x={540} y={332} w={300} h={56} r={4} tone="muted" label="Greet::Done" sub="polled again: panics" mono />
      <Text x={20} y={286} anchor="start" muted>
        Each poll runs from the state it's in
      </Text>
      <Text x={20} y={308} anchor="start" muted>
        to the next .await that's pending, or to the end.
      </Text>
      <Text x={20} y={346} anchor="start" muted>
        name lives across the .await, so Waiting holds it.
      </Text>
      <Text x={20} y={368} anchor="start" muted>
        What's dropped before an .await isn't stored at all.
      </Text>
      <Text x={20} y={440} anchor="start" muted>
        rustc writes this enum and its poll for every async fn and async block, borrow-checked like any other code.
      </Text>
    </Figure>
  )
}
