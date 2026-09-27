import { StrictMode } from "react"
import { createRoot } from "react-dom/client"

import App from "./app/app"
import { aliasMap } from "./content"
import { initProgress } from "./progress/store"
import "./index.css"

initProgress(aliasMap)

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
