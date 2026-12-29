import { useEffect, useState, useCallback, useRef } from 'react';
import { view, useService } from '@rabjs/react';
import { useSearchParams } from 'react-router';
import { ArrowUp, ChevronLeft, ChevronRight, X, Calendar, Filter, NotebookPen } from 'lucide-react';
import { MemoService } from '../../services/memo.service';
import { MemoPollingService } from '../../services/memo-polling.service';
import { AuthService } from '../../services/auth.service';
import { MemoEditor } from './components/memo-editor';
import { Composer } from './components/composer';
import { toast } from '../../services/toast.service';
import { MemoList } from './components/memo-list';
import type { MemoEditorFormRef } from '../../components/memo-editor-form';
import type { MemoListItemDto } from '@aimo/dto';
import { SearchSortBar } from './components/search-sort-bar';
import { CategoryFilter } from './components/category-filter';
import { Layout } from '../../components/layout';
import { CalendarHeatmap } from '../../components/calendar-heatmap';
import { OnThisDayBanner } from './components/on-this-day-banner';
import { DailyRecommendations } from './components/daily-recommendations';
import { TagList } from './components/tag-list';
import { MemoDetailModal } from './components/memo-detail-modal';
import { RelatedMemosModal } from './components/related-memos-modal';

// LocalStorage key for heatmap collapsed state
const HEATMAP_COLLAPSED_KEY = 'aimo:heatmap:collapsed';
const HEATMAP_COMPACT_QUERY = '(max-width: 1100px)';

function getIsCompactLayout(): boolean {
  if (typeof window === 'undefined') {
    return false;
  }
  return window.matchMedia(HEATMAP_COMPACT_QUERY).matches;
}

/**
 * Load collapsed state from localStorage
 */
function loadCollapsedState(): boolean {
  try {
    const saved = localStorage.getItem(HEATMAP_COLLAPSED_KEY);
    return saved === 'true';
  } catch {
    return false;
  }
}

/**
 * Save collapsed state to localStorage
 */
function saveCollapsedState(collapsed: boolean): void {
  try {
    localStorage.setItem(HEATMAP_COLLAPSED_KEY, String(collapsed));
  } catch {
    // localStorage might not be available
  }
}

export const HomePage = view(() => {
  const memoService = useService(MemoService);
  const pollingService = useService(MemoPollingService);
  const authService = useService(AuthService);
  const [, setSearchParams] = useSearchParams();
  const [showScrollTop, setShowScrollTop] = useState(false);
  const memoEditorRef = useRef<MemoEditorFormRef>(null);
  const [isCompact, setIsCompact] = useState(getIsCompactLayout);
  const [isCollapsed, setIsCollapsed] = useState(() =>
    getIsCompactLayout() ? true : loadCollapsedState()
  );
  const [selectedMemoId, setSelectedMemoId] = useState<string | null>(null);
  const [selection, setSelection] = useState<MemoListItemDto[] | null>(null);
  const [composing, setComposing] = useState(false);
  const toggleSource = (memo: MemoListItemDto) => {
    if (!selection || memo.uid !== authService.user?.uid) return;
    if (selection.some(item => item.memoId === memo.memoId)) {
      setSelection(selection.filter(item => item.memoId !== memo.memoId));
    } else if (selection.length < 20) {
      setSelection([...selection, memo]);
    } else {
      toast.info('一次最多选择 20 条笔记');
    }
  };
  const [fromCard, setFromCard] = useState(false);
  const [showRelatedModal, setShowRelatedModal] = useState(false);
  const [selectedMemoForRelated, setSelectedMemoForRelated] = useState<MemoListItemDto | null>(
    null
  );

  useEffect(() => {
    const mediaQuery = window.matchMedia(HEATMAP_COMPACT_QUERY);
    const handleChange = () => {
      setIsCompact(mediaQuery.matches);
    };

    handleChange();
    mediaQuery.addEventListener('change', handleChange);
    return () => mediaQuery.removeEventListener('change', handleChange);
  }, []);

  useEffect(() => {
    if (isCompact) {
      setIsCollapsed(true);
    } else {
      setIsCollapsed(loadCollapsedState());
    }
  }, [isCompact]);

  const readMemo = useCallback((params: URLSearchParams) => {
    const id = params.get('memo');
    const card = params.get('view') === 'card';
    // The card opens a private detail by ID even when it isn't in the first page.
    setFromCard(card && !!id && /^[a-zA-Z0-9_-]{1,128}$/.test(id));
    setSelectedMemoId(id || null);
  }, []);

  // Parse URL params on mount and when URL changes
  useEffect(() => {
    const urlParams = new URLSearchParams(window.location.search);
    const dateParam = urlParams.get('date');
    const tagParam = urlParams.get('tag');
    const tagsParams = urlParams.getAll('tags');

    if (dateParam && /^\d{4}-\d{2}-\d{2}$/.test(dateParam)) {
      memoService.setSelectedDate(dateParam);
    } else {
      memoService.setSelectedDate(null);
    }

    // Handle tags from URL
    if (tagsParams.length > 0) {
      memoService.tagFilter = tagsParams;
    } else if (tagParam) {
      // Single tag
      memoService.setTagFilter(tagParam);
    } else {
      memoService.setTagFilter(null);
    }

    readMemo(urlParams);
  }, [memoService, readMemo]);

  // Update URL when selected date changes
  useEffect(() => {
    setSearchParams(
      (prev) => {
        const next = new URLSearchParams(prev);
        if (memoService.selectedDate) {
          next.set('date', memoService.selectedDate);
        } else {
          next.delete('date');
        }
        return next;
      },
      { replace: true }
    );
  }, [memoService.selectedDate, setSearchParams]);

  // Update URL when tag filter changes
  useEffect(() => {
    if (memoService.tagFilter.length > 0) {
      const newParams = new URLSearchParams();
      memoService.tagFilter.forEach((tag) => {
        newParams.append('tags', tag);
      });
      setSearchParams(newParams, { replace: true });
    } else {
      setSearchParams(
        (prev) => {
          const next = new URLSearchParams(prev);
          next.delete('tags');
          next.delete('tag');
          return next;
        },
        { replace: true }
      );
    }
  }, [memoService.tagFilter, setSearchParams]);

  // Update URL when selected memo changes
  useEffect(() => {
    setSearchParams(
      (prev) => {
        const next = new URLSearchParams(prev);
        if (selectedMemoId) {
          next.set('memo', encodeURIComponent(selectedMemoId));
        } else {
          next.delete('memo');
        }
        if (fromCard) next.set('view', 'card');
        else if (next.get('view') === 'card') next.delete('view');
        return next;
      },
      { replace: true }
    );
  }, [selectedMemoId, fromCard, setSearchParams]);

  // Handle browser back/forward buttons
  useEffect(() => {
    const handlePopState = () => {
      const urlParams = new URLSearchParams(window.location.search);
      const tagParam = urlParams.get('tag');
      const tagsParams = urlParams.getAll('tags');

      if (tagsParams.length > 0) {
        // Tags from URL
        memoService.tagFilter = tagsParams;
      } else if (tagParam && !memoService.tagFilter.includes(tagParam)) {
        memoService.setTagFilter(tagParam);
      } else if (!tagParam && !tagsParams.length && memoService.tagFilter.length > 0) {
        memoService.clearAllTagFilters();
      }

      readMemo(urlParams);
    };

    window.addEventListener('popstate', handlePopState);
    return () => window.removeEventListener('popstate', handlePopState);
  }, [memoService, readMemo]);

  useEffect(() => {
    const onQuickSave = () => {
      if (!memoService.loading && memoService.page === 1) void memoService.fetchMemos();
      void memoService.fetchActivityStats();
    };
    window.addEventListener('aimo:quick-saved', onQuickSave);
    return () => window.removeEventListener('aimo:quick-saved', onQuickSave);
  }, [memoService]);

  // Open RelatedMemosModal when selectedMemoId changes
  useEffect(() => {
    if (fromCard) {
      setShowRelatedModal(false);
      return;
    }
    if (selectedMemoId) {
      // Find the memo from memoService.memos
      const memo = memoService.memos.find((m) => m.memoId === selectedMemoId);
      if (memo) {
        setSelectedMemoForRelated(memo as MemoListItemDto);
        setShowRelatedModal(true);
      }
    }
  }, [selectedMemoId, fromCard, memoService.memos]);

  // Fetch user info on mount to keep it up to date
  useEffect(() => {
    authService.checkAuth();
  }, [authService]);

  // Fetch memos on mount (only once)
  useEffect(() => {
    memoService.fetchMemos();
    memoService.fetchActivityStats();
  }, [memoService]);

  // Start polling on mount, stop on unmount
  useEffect(() => {
    pollingService.startPolling();

    return () => {
      pollingService.stopPolling();
    };
  }, [pollingService]);

  // Toggle collapsed state
  const toggleCollapsed = useCallback(() => {
    setIsCollapsed((prev) => {
      const newValue = !prev;
      saveCollapsedState(newValue);
      return newValue;
    });
  }, []);

  const handleQuoteMemo = useCallback((memo: MemoListItemDto) => {
    memoEditorRef.current?.addRelation(memo);
    const editorEl = document.querySelector('[aria-label="Create new memo"]');
    if (editorEl) {
      editorEl.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
    setTimeout(() => {
      memoEditorRef.current?.focusTextarea();
    }, 300);
  }, []);

  // 侧栏弹窗（今日推荐、历史的今天）引用后，窄屏要收起覆盖层，输入框才看得见
  const handleQuoteFromSidebar = useCallback(
    (memo: MemoListItemDto) => {
      if (getIsCompactLayout()) {
        setIsCollapsed(true);
      }
      handleQuoteMemo(memo);
    },
    [handleQuoteMemo]
  );

  const toggleButton = (
    <button
      onClick={toggleCollapsed}
      className={`flex items-center justify-center w-6 h-6 rounded-md bg-gray-100 dark:bg-dark-800 text-gray-500 dark:text-gray-400 hover:text-primary-600 dark:hover:text-primary-400 hover:bg-gray-200 dark:hover:bg-dark-700 transition-colors ${
        isCollapsed ? 'shadow-sm' : ''
      }`}
      title={isCollapsed ? '展开活跃度' : '收起活跃度'}
      aria-label={isCollapsed ? '展开活跃度' : '收起活跃度'}
    >
      {isCollapsed ? <ChevronRight size={14} /> : <ChevronLeft size={14} />}
    </button>
  );

  // Handle scroll event to show/hide the scroll-to-top button
  const handleScroll = (e: React.UIEvent<HTMLDivElement>) => {
    const scrollDistance = e.currentTarget.scrollTop;
    setShowScrollTop(scrollDistance > 200);
  };

  // Scroll to top smoothly
  const scrollToTop = () => {
    const container = document.getElementById('memo-list-container');
    if (container) {
      container.scrollTo({ top: 0, behavior: 'smooth' });
    }
  };

  return (
    <Layout>
      <div className="flex-1 flex w-full overflow-hidden relative justify-center">
        {/* Centered Container - Sidebar + Memo as a whole */}
        <div
          className={`flex h-full ${isCompact || isCollapsed ? 'justify-center' : 'gap-0'}`}
          style={{
            minWidth: isCompact ? '100%' : undefined,
          }}
        >
          {isCollapsed && (
            <div className="absolute left-4 top-4 z-20 flex items-center">{toggleButton}</div>
          )}
          {/* Heatmap Sidebar - Collapsible */}
          <div
            className={`${
              isCompact ? 'absolute left-0 top-0 h-full z-30 shadow-lg' : 'flex-shrink-0'
            } dark:bg-dark-900 transition-all duration-300 ease-in-out overflow-hidden ${
              isCollapsed ? 'w-0 opacity-0 pointer-events-none' : 'w-[300px] opacity-100'
            }`}
          >
            <div className="w-[300px] h-full flex flex-col p-4 pt-5 overflow-y-auto">
              {/* Heatmap Section */}
              <div className="flex-shrink-0">
                <div className="flex items-center justify-end mb-0">{toggleButton}</div>
                <CalendarHeatmap
                  data={memoService.activityData}
                  selectedDate={memoService.selectedDate}
                  onDateSelect={(date) => {
                    // Toggle date filter: if clicking the same date, clear the filter
                    if (memoService.selectedDate === date) {
                      memoService.setSelectedDate(null);
                    } else {
                      memoService.setSelectedDate(date);
                    }
                  }}
                />
              </div>

              {/* On This Day Banner - Below heatmap */}
              <div className="flex-shrink-0">
                <OnThisDayBanner onQuote={handleQuoteFromSidebar} />
              </div>

              {/* Daily Recommendations - AI curated memos */}
              <div className="flex-shrink-0">
                <DailyRecommendations onQuote={handleQuoteFromSidebar} />
              </div>

              {/* Tag List - Shows all tags with usage counts */}
              <div className="flex-shrink-0">
                <TagList />
              </div>

              {/* Reserved space for future features */}
              <div className="flex-1 mt-6">{/* Future features will be added here */}</div>
            </div>
          </div>

          {/* Main Content Area */}
          <div
            className={`overflow-hidden flex justify-center ${isCollapsed && !isCompact ? '' : 'flex-1'} w-[640px]`}
          >
            <div className="w-full h-full flex flex-col">
              {/* Top Search Bar - Fixed, part of the content area */}
              <header className="flex-shrink-0 sticky top-0 z-40 px-4 pt-4 pb-2">
                <div className="flex items-center gap-3 flex-wrap">
                  {/* Date Filter Status */}
                  {memoService.selectedDate && (
                    <div className="flex items-center gap-2">
                      <div className="flex items-center gap-1.5 px-3 py-1.5 bg-primary-50 dark:bg-primary-900/20 border border-primary-200 dark:border-primary-800 rounded-lg">
                        <Calendar size={14} className="text-primary-600 dark:text-primary-400" />
                        <span className="text-sm text-primary-700 dark:text-primary-300">
                          {memoService.selectedDate}
                        </span>
                        <button
                          onClick={() => memoService.setSelectedDate(null)}
                          className="ml-1 p-0.5 text-primary-500 dark:text-primary-400 hover:text-primary-700 dark:hover:text-primary-200 hover:bg-primary-100 dark:hover:bg-primary-800 rounded transition-colors"
                          aria-label="清除日期筛选"
                          title="清除日期筛选"
                        >
                          <X size={14} />
                        </button>
                      </div>
                    </div>
                  )}

                  {/* Tag Filter Status */}
                  {memoService.tagFilter.length > 0 && (
                    <div className="flex items-center gap-2">
                      <div className="flex items-center gap-1.5 px-3 py-1.5 bg-blue-50 dark:bg-blue-900/20 border border-blue-200 dark:border-blue-800 rounded-lg">
                        <Filter size={14} className="text-blue-600 dark:text-blue-400" />
                        <span className="text-sm text-blue-600 dark:text-blue-400 font-medium">
                          筛选:
                        </span>
                        <div className="flex items-center gap-1">
                          {memoService.tagFilter.map((tag, index) => (
                            <div key={tag} className="flex items-center">
                              <span className="text-sm text-blue-700 dark:text-blue-300">
                                #{tag}
                              </span>
                              <button
                                onClick={() => memoService.toggleTagInFilter(tag)}
                                className="ml-0.5 p-0.5 text-blue-500 dark:text-blue-400 hover:text-blue-700 dark:hover:text-blue-200 hover:bg-blue-100 dark:hover:bg-blue-800 rounded transition-colors"
                                aria-label={`移除标签 ${tag}`}
                                title={`移除标签 ${tag}`}
                              >
                                <X size={12} />
                              </button>
                              {index < memoService.tagFilter.length - 1 && (
                                <span className="text-blue-400 mx-1">+</span>
                              )}
                            </div>
                          ))}
                        </div>
                        {/* Clear all button */}
                        {memoService.tagFilter.length > 0 && (
                          <button
                            onClick={() => memoService.clearAllTagFilters()}
                            className="ml-1 p-0.5 text-blue-500 dark:text-blue-400 hover:text-blue-700 dark:hover:text-blue-200 hover:bg-blue-100 dark:hover:bg-blue-800 rounded transition-colors"
                            aria-label="清除所有标签筛选"
                            title="清除所有标签筛选"
                          >
                            <X size={14} />
                          </button>
                        )}
                      </div>
                    </div>
                  )}

                  <CategoryFilter />
                  <button
                    type="button"
                    aria-pressed={!!selection}
                    className="flex shrink-0 items-center gap-1.5 rounded-lg px-2.5 py-2 text-sm text-gray-700 hover:bg-primary-50 aria-pressed:bg-primary-50 aria-pressed:text-primary-800 dark:text-gray-200 dark:hover:bg-dark-800 dark:aria-pressed:bg-primary-950 dark:aria-pressed:text-primary-200"
                    onClick={() => setSelection(selection ? null : [])}
                  >
                    <NotebookPen size={16} />{selection ? '取消选择' : '组合写作'}
                  </button>
                  {/* Search + Sort Bar */}
                  <div className="ml-auto">
                    <SearchSortBar />
                  </div>
                </div>
              </header>

              {selection && (
                <div className="mx-4 mt-2 flex items-center justify-between gap-2 rounded-xl bg-primary-50 py-2 pl-4 pr-2 text-sm text-primary-900 dark:bg-primary-950 dark:text-primary-100">
                  <span aria-live="polite">{selection.length ? '已选 ' + selection.length + ' 条素材' : '勾选至少两条笔记，可跨搜索选择'}</span>
                  <button type="button" disabled={selection.length < 2}
                    className="shrink-0 rounded-lg bg-primary-700 px-4 py-2 text-white hover:bg-primary-800 disabled:opacity-50"
                    onClick={() => setComposing(true)}>开始写作</button>
                </div>
              )}
              {composing && selection && authService.user && selection.every(m => m.uid === authService.user?.uid) && (
                <Composer sources={selection} onClose={() => setComposing(false)}
                  onSaved={() => {
                    setComposing(false);
                    setSelection(null);
                    toast.success('已保存为私密笔记');
                    void memoService.fetchMemos(true);
                    void memoService.fetchActivityStats();
                  }}
                />
              )}
              {/* Memo Editor - Fixed */}
              <div hidden={!!selection} className="px-4 pb-0 flex-shrink-0 mt-0.5">
                <section aria-label="Create new memo">
                  <MemoEditor ref={memoEditorRef} />
                </section>
              </div>

              {/* Memos List - Scrollable */}
              <div
                id="memo-list-container"
                className="flex-1 overflow-y-auto mt-6 pb-8 min-h-0 px-4 relative"
                onScroll={handleScroll}
              >
                <section aria-label="Your memos">
                  <MemoList selected={selection} onSelect={toggleSource} onQuote={handleQuoteMemo} onMemoClick={setSelectedMemoId} />
                </section>

                {/* Scroll to Top Button */}
                {showScrollTop && (
                  <button
                    onClick={scrollToTop}
                    className="fixed bottom-8 right-8 p-3 bg-primary-500 hover:bg-primary-600 dark:bg-primary-600 dark:hover:bg-primary-500 text-white rounded-full shadow-lg transition-all duration-300 hover:scale-110 animate-fade-in"
                    aria-label="Scroll to top"
                  >
                    <ArrowUp size={20} />
                  </button>
                )}
              </div>
            </div>
          </div>
        </div>
      </div>

      {fromCard && selectedMemoId && (
        <MemoDetailModal
          key={selectedMemoId}
          isOpen
          memoId={selectedMemoId}
          onQuote={handleQuoteFromSidebar}
          onClose={() => {
            setSelectedMemoId(null);
            setFromCard(false);
          }}
        />
      )}

      {/* Related Memos Modal */}
      <RelatedMemosModal
        isOpen={showRelatedModal}
        onClose={() => {
          setShowRelatedModal(false);
          setSelectedMemoId(null);
        }}
        memo={selectedMemoForRelated}
        onMemoClick={(memo) => {
          // Set the clicked memo and open RelatedMemosModal
          setSelectedMemoForRelated(memo as MemoListItemDto);
          setSelectedMemoId(memo.memoId);
          setShowRelatedModal(true);
        }}
      />
    </Layout>
  );
});
