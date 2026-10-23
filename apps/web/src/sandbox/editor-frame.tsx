import { AppWindowIcon } from "lucide-react"

import { Button } from "@/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/ui/tooltip"
import { type EditorInfo, editorUrl } from "./editor"

/**
 * VS Code in node 1, in a frame, through the runner at `base`. The clipboard is allowed for copy and
 * paste inside the editor, and the local network for a page from the web to load the editor from the
 * runner's machine, which Chrome asks the learner to allow.
 */
export function EditorFrame({ base, editor, folder, file }: { base: string; editor: EditorInfo; folder?: string; file?: string }) {
  return (
    <iframe
      title="VS Code"
      src={editorUrl(base, editor, folder, file)}
      allow="clipboard-read; clipboard-write; local-network-access"
      className="size-full border-0 bg-background"
    />
  )
}

/** the same address in a browser tab of its own, for a browser that refuses the frame */
export function EditorTabLink({ base, editor, folder, file }: { base: string; editor: EditorInfo; folder?: string; file?: string }) {
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <Button asChild variant="ghost" size="icon-sm" className="size-7 text-muted-foreground">
          <a href={editorUrl(base, editor, folder, file)} target="_blank" rel="noreferrer" aria-label="Open the editor in a new tab">
            <AppWindowIcon className="size-3.5" />
          </a>
        </Button>
      </TooltipTrigger>
      <TooltipContent>Open the editor in a new tab</TooltipContent>
    </Tooltip>
  )
}
