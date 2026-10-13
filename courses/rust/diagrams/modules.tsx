import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one module of the restaurant in ModuleFiles: its box in the module tree, its file, and the arrow between */
function ModuleRow({ y, x, path, items, file, found }: { y: number; x: number; path: string; items: string; file: string; found: string }) {
  return (
    <g>
      <Box x={x} y={y} w={330 - x} h={56} tone="accent" label={path} sub={items} mono />
      <Arrow
        points={[
          [330, y + 28],
          [470, y + 28],
        ]}
        label="body in"
        labelAt={[400, y + 16]}
      />
      <Box x={470} y={y} w={350} h={56} tone="plain" label={file} sub={found} mono />
    </g>
  )
}

/** the restaurant's module tree beside the files rustc reads for it, the newer naming and the older mod.rs one */
export function ModuleFiles({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 390"
      label="Left, the module tree: crate, holding front_of_house, holding hosting. Right, the file each module's body is in. crate is src/lib.rs, the crate root. crate::front_of_house is src/front_of_house.rs, found because src/lib.rs says mod front_of_house;. crate::front_of_house::hosting is src/front_of_house/hosting.rs, found because src/front_of_house.rs says pub mod hosting;. The folder src/front_of_house is named after the parent module. Below, the older names, still accepted: src/front_of_house/mod.rs for front_of_house, and src/front_of_house/hosting/mod.rs for hosting. A module with files under both names is error E0761, and with neither is error E0583."
      caption={caption}
    >
      <Text x={180} y={20} bold size={14}>
        the module tree
      </Text>
      <Text x={645} y={20} bold size={14}>
        the files
      </Text>
      <ModuleRow y={44} x={10} path="crate" items="mod front_of_house;  eat_at_restaurant" file="src/lib.rs" found="the crate root, given to rustc" />
      <ModuleRow
        y={128}
        x={40}
        path="crate::front_of_house"
        items="pub mod hosting;"
        file="src/front_of_house.rs"
        found="from mod front_of_house; in src/lib.rs"
      />
      <ModuleRow
        y={212}
        x={70}
        path="…::hosting"
        items="add_to_waitlist"
        file="src/front_of_house/hosting.rs"
        found="from pub mod hosting; in src/front_of_house.rs"
      />
      <path d="M24,100 L24,156 L40,156" className="fill-none stroke-muted-foreground stroke-[1.25]" />
      <path d="M54,184 L54,240 L70,240" className="fill-none stroke-muted-foreground stroke-[1.25]" />
      <Box x={470} y={294} w={350} h={56} tone="muted" dashed label="src/front_of_house/mod.rs" sub="the older name for the same module, still accepted" mono />
      <Text x={20} y={310} anchor="start" size={12} muted>
        A child's file goes in a folder named after its parent.
      </Text>
      <Text x={20} y={330} anchor="start" size={12} muted>
        Both names for one module: E0761. Neither: E0583.
      </Text>
      <Text x={645} y={372} size={11} muted mono>
        and hosting's older name is src/front_of_house/hosting/mod.rs
      </Text>
    </Figure>
  )
}
