export interface User {
  uid: string
  email?: string
  nickname?: string
  avatar?: string
  phone?: string
}

export interface MediaProperties {
  duration?: number
  width?: number
  height?: number
  coverUrl?: string
}

export interface Attachment {
  attachmentId: string
  filename: string
  url: string
  type: string
  size: number
  createdAt: number
  properties?: MediaProperties
  coverUrl?: string
}

export interface Tag {
  tagId: string
  name: string
  uid?: string
  createdAt?: number
  updatedAt?: number
}

export interface Category {
  categoryId: string
  name: string
  color?: string
  description?: string
  uid?: string
  createdAt?: number
  updatedAt?: number
}

export interface MemoLocation {
  name?: string
  address?: string
  country?: string
  province?: string
  city?: string
  district?: string
  latitude?: number
  longitude?: number
  coordinateType?: string
  source?: string
}

export interface Memo {
  pending?: boolean
  memoId: string
  uid: string
  content: string
  type: string
  categoryId?: string
  isPublic?: boolean
  source?: string
  location?: MemoLocation
  attachments?: Attachment[]
  relations?: Memo[]
  tags?: Tag[]
  createdAt: number
  updatedAt: number
  relevanceScore?: number
  similarity?: number
}

export interface MemoPage {
  items: Memo[]
  pagination?: PageInfo
  total?: number
  totalPages?: number
}

interface PageInfo {
  total: number
  limit: number
  page: number
  totalPages: number
}

export class MemoFilter {
  categoryId: string = ''
  categoryName: string = ''
  tagIds: string[] = []
  tagNames: string[] = []
  startDate: string = ''
  endDate: string = ''
  sortBy: string = 'createdAt'
  sortOrder: string = 'desc'
}
