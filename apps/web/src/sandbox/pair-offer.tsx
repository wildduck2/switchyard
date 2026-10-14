import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/ui/alert-dialog"
import { runner, useRunner } from "./runner-client"
import { shownHost } from "./runner-url"

/**
 * The question a pair link to a runner on another machine asks before it pairs: that runner would
 * get this browser's terminals, so a link cannot send them there without the learner's yes.
 */
export function PairOffer() {
  const offer = useRunner((s) => s.offer)
  return (
    <AlertDialog open={!!offer} onOpenChange={(open) => !open && runner.declineOffer()}>
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>Pair with the runner at {offer ? shownHost(offer.url) : ""}?</AlertDialogTitle>
          <AlertDialogDescription>
            That runner is on another machine. This browser's terminals, checks and editor would run there, and what you type in them would go to it. Pair only
            with a runner you started.
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel>Cancel</AlertDialogCancel>
          {/* the offer as rendered: closing the dialog may clear it before this runs */}
          <AlertDialogAction onClick={() => offer && runner.pair(offer.token, offer.url)}>Pair</AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  )
}
