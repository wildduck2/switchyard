import { StrictMode } from "react"
import { createRoot } from "react-dom/client"

import App from "./app/app"
import { aliasMap } from "./content"
import { initProgress } from "./progress/store"
import { initStudy } from "./study/store"
import "./index.css"

initProgress(aliasMap)
initStudy(aliasMap)

const root = document.getElementById("root")
if (!root) throw new Error("index.html needs a #root element")
createRoot(root).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
