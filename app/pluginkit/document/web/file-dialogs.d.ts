import type { DocumentEditor, DocumentSync } from './document-sync.js'

export class FileDialogs<Contents> {
  constructor(options: {
    sync: DocumentSync<Contents>
    editor: DocumentEditor<Contents> & { readonly isEmpty: boolean }
    types: { description: string; accept: Record<string, string[]> }[]
    draftName: string
  })
  save(elsewhere?: boolean): Promise<void>
  open(): Promise<void>
}
