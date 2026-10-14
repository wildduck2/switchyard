import { Button } from "@/ui/button"

export function NotFound({ title = "Nothing here", text = "That page does not exist, or it moved." }: { title?: string; text?: string }) {
  return (
    <div className="mx-auto flex max-w-md flex-col items-center gap-3 px-5 py-24 text-center">
      <h1 className="text-xl font-semibold">{title}</h1>
      <p className="text-sm text-muted-foreground">{text}</p>
      <Button variant="outline" asChild>
        <a href="#/">Go home</a>
      </Button>
    </div>
  )
}
