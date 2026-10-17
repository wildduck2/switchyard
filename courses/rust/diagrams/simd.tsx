import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the four lanes of a 128-bit NEON register, drawn twice: the chunk that is loaded and the accumulator */
const LANES = [0, 1, 2, 3]

/** a sum written one at a time and four at a time, and what the build assumes about the processor */
export function SimdLanes({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 596"
      label="The same sum of a slice of f32, written one at a time and four at a time. At the top, the plain loop, t plus equals x: for a slice of i32 the compiler rewrites it into vector instructions by itself, but for f32 it will not, because floating-point addition is not associative and summing four lanes separately before adding the lanes together is exactly that regrouping, which would change the answer in the last bit. In the middle, the regrouping written by hand. as_chunks of 4 splits 1026 readings into 256 chunks of four and a tail of two. vdupq_n_f32 of 0.0 makes an accumulator of four lanes, all zero. For each chunk, vld1q_f32 loads its four readings into a register and vaddq_f32 adds them to the accumulator lane by lane, so lane 0 holds the sum of every chunk's first reading, lane 1 of every second, and so on. vaddvq_f32 then folds the four lanes into one f32, and the two readings in the tail are added one at a time, which gives 525825, the same answer the plain loop gives. At the bottom, what the build assumes: rustc print cfg lists one target feature, neon, because every aarch64 processor has it and a binary must run on the oldest the target supports; minus C target-cpu equals native raises that to six features on this machine, free speed for a binary that will never leave it and an illegal instruction on an older one; and the attribute target_feature enable neon makes the function unsafe to call, because the promise that the processor has the feature is now the caller's."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        one at a time
      </Text>
      <Box
        x={20}
        y={40}
        w={940}
        h={66}
        r={6}
        tone="plain"
        label="for x in xs { t += x }"
        sub="i32: the compiler writes the lanes for you — f32: it will not, because (a + b) + c and a + (b + c) can differ"
        mono
      />
      <Text x={20} y={136} anchor="start" bold size={14}>
        four at a time, by hand
      </Text>
      <Text x={960} y={136} anchor="end" muted size={12.5}>
        xs.as_chunks::&lt;4&gt;() → 256 chunks, and a tail of 2
      </Text>
      {LANES.map((lane) => (
        <Box key={`load-${lane}`} x={20 + lane * 200} y={154} w={180} h={58} r={4} tone="accent" label={`c[${lane}]`} sub="vld1q_f32" mono />
      ))}
      <Box x={820} y={154} w={140} h={58} r={4} tone="muted" label="× 256" mono />
      {LANES.map((lane) => (
        <Arrow
          key={`add-${lane}`}
          points={[
            [110 + lane * 200, 212],
            [110 + lane * 200, 244],
          ]}
          tone="success"
        />
      ))}
      <Text x={960} y={228} anchor="end" muted size={12.5}>
        vaddq_f32: lane by lane
      </Text>
      {LANES.map((lane) => (
        <Box
          key={`acc-${lane}`}
          x={20 + lane * 200}
          y={244}
          w={180}
          h={58}
          r={4}
          tone="success"
          label={`acc[${lane}]`}
          sub={`every chunk's ${lane === 0 ? "first" : lane === 1 ? "second" : lane === 2 ? "third" : "fourth"}`}
          mono
        />
      ))}
      {LANES.map((lane) => (
        <Arrow
          key={`fold-${lane}`}
          points={[
            [110 + lane * 200, 302],
            [110 + lane * 200, 330],
            [330, 330],
            [330, 358],
          ]}
          tone="success"
        />
      ))}
      <Box x={20} y={358} w={620} h={58} r={4} tone="success" label="vaddvq_f32(acc)" sub="the four lanes, folded into one f32" mono />
      <Arrow
        points={[
          [640, 387],
          [680, 387],
        ]}
      />
      <Box x={680} y={358} w={280} h={58} r={4} tone="strong" label="525825" sub="+ the tail, one at a time" mono />
      <Text x={20} y={452} anchor="start" bold size={14}>
        what the build assumes about the processor
      </Text>
      <Box x={20} y={470} w={300} h={78} r={4} tone="accent" label="rustc --print cfg" sub='target_feature="neon", and nothing else' mono />
      <Box
        x={340}
        y={470}
        w={300}
        h={78}
        r={4}
        tone="warning"
        label="-C target-cpu=native"
        sub="six features here — an illegal instruction on an older machine"
        mono
      />
      <Box
        x={660}
        y={470}
        w={300}
        h={78}
        r={4}
        tone="danger"
        label="#[target_feature(enable = ...)]"
        sub="the function is unsafe: the promise is the caller's"
        mono
      />
    </Figure>
  )
}
