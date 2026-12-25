/** The document a page edits (see `DocumentSync`). `Contents` is a file's text as parsed. */
export interface DocumentEditor<Contents> {
  readonly revision: number
  readonly edited: boolean
  markSaved(revision: number): void
  text(): string
  parse(text: string): Contents | Promise<Contents>
  load(contents: Contents): void
  replace(contents: Contents): void
  owns?(contents: Contents): boolean
  annotatedName?(fileName: string): string
}

export class DocumentSync<Contents> {
  constructor(options: {
    editor: DocumentEditor<Contents>
    whenIdle?: () => Promise<void>
    onStatus?: () => void
    sendDelay?: number
  })
  readonly path: string
  readonly isDraft: boolean
  readonly blocked: boolean
  readonly fileName: string
  readonly suggestedName: string
  load(): Promise<void>
  schedule(): void
  flush(): Promise<void>
  save(): void
  saveTo(path: string): Promise<void>
  open(path: string): Promise<void>
}
