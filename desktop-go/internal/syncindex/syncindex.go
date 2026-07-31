package syncindex

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sync"
	"time"
)

type Entry struct {
	Hash string `json:"hash"`
	Path string `json:"path"`
	Size int64  `json:"size"`
}

// ReconcileResult 启动核对结果
type ReconcileResult struct {
	Total   int
	Kept    int
	Removed int
	Epoch   int64
}

type Service struct {
	mu sync.RWMutex
	path   string
	byHash map[string]Entry
	epoch  int64
	// keepMissingInIndex 为 true（默认）时：磁盘文件缺失仍保留索引并允许秒传跳过。
	// 对应桌面配置 reTransferIfDeleted=false。
	keepMissingInIndex bool
}

func New(archiveRoot string) *Service {
	s := &Service{
		path:               filepath.Join(archiveRoot, ".photomate_index.json"),
		byHash:             map[string]Entry{},
		keepMissingInIndex: true,
	}
	s.load()
	return s
}

// SetKeepMissingInIndex 控制「备份文件被删后是否仍视为已传输」。
// keep=true：不剔除、秒传仍跳过（默认）；keep=false：剔除缺失项并允许再次接收。
func (s *Service) SetKeepMissingInIndex(keep bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.keepMissingInIndex = keep
}

func (s *Service) KeepMissingInIndex() bool {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.keepMissingInIndex
}

func (s *Service) load() {
	data, err := os.ReadFile(s.path)
	if err != nil {
		return
	}
	var entries []Entry
	if json.Unmarshal(data, &entries) == nil {
		for _, e := range entries {
			if e.Hash != "" {
				s.byHash[e.Hash] = e
			}
		}
	}
	s.loadEpoch()
}

func (s *Service) epochPath() string {
	return filepath.Join(filepath.Dir(s.path), ".photomate_index_epoch")
}

func (s *Service) loadEpoch() {
	data, err := os.ReadFile(s.epochPath())
	if err != nil {
		return
	}
	var n int64
	if json.Unmarshal(data, &n) == nil {
		s.epoch = n
	}
}

func (s *Service) saveEpochLocked() {
	data, _ := json.Marshal(s.epoch)
	_ = os.WriteFile(s.epochPath(), data, 0o644)
}

func (s *Service) flush() {
	entries := make([]Entry, 0, len(s.byHash))
	for _, e := range s.byHash {
		entries = append(entries, e)
	}
	data, _ := json.MarshalIndent(entries, "", "  ")
	_ = os.WriteFile(s.path, data, 0o644)
}

func (s *Service) UpdateArchiveRoot(root string) {
	s.mu.Lock()
	keep := s.keepMissingInIndex
	s.path = filepath.Join(root, ".photomate_index.json")
	s.byHash = map[string]Entry{}
	s.epoch = 0
	s.load()
	s.keepMissingInIndex = keep
	s.mu.Unlock()
	_ = s.Reconcile()
}

// Epoch 索引核对世代；手机端据此刷新本地「已同步」缓存
func (s *Service) Epoch() int64 {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.epoch
}

// HasHash 判断是否可秒传。
// keepMissingInIndex=true：索引命中且 size 一致即可（文件被删仍跳过）。
// keepMissingInIndex=false：还需磁盘文件存在，否则剔除索引并返回 false。
func (s *Service) HasHash(hash string, size int64) bool {
	s.mu.RLock()
	e, ok := s.byHash[hash]
	keep := s.keepMissingInIndex
	s.mu.RUnlock()
	if !ok || e.Size != size {
		return false
	}
	if fileStillValid(e.Path, size) {
		return true
	}
	if keep {
		return true
	}
	s.Remove(hash)
	return false
}

func fileStillValid(path string, size int64) bool {
	if path == "" {
		return false
	}
	st, err := os.Stat(path)
	if err != nil {
		return false
	}
	if st.IsDir() {
		return false
	}
	return st.Size() == size
}

func (s *Service) Add(hash, path string, size int64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.byHash[hash] = Entry{Hash: hash, Path: path, Size: size}
	s.flush()
}

// Remove 删除一条秒传记录（磁盘文件已不存在时）
func (s *Service) Remove(hash string) {
	if hash == "" {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.byHash[hash]; !ok {
		return
	}
	delete(s.byHash, hash)
	s.flush()
}

// Reconcile 扫描索引。
// keepMissingInIndex=true：保留缺失项、不抬 epoch（避免手机误清缓存重传）。
// keepMissingInIndex=false：剔除缺失项并更新 epoch（允许再次传输）。
func (s *Service) Reconcile() ReconcileResult {
	s.mu.Lock()
	defer s.mu.Unlock()

	total := len(s.byHash)
	if s.keepMissingInIndex {
		return ReconcileResult{Total: total, Kept: total, Removed: 0, Epoch: s.epoch}
	}

	kept := make(map[string]Entry, total)
	removed := 0
	for hash, e := range s.byHash {
		if fileStillValid(e.Path, e.Size) {
			kept[hash] = e
			continue
		}
		removed++
	}
	s.byHash = kept
	s.epoch = time.Now().UnixMilli()
	s.saveEpochLocked()
	if removed > 0 {
		s.flush()
	}
	return ReconcileResult{Total: total, Kept: len(kept), Removed: removed, Epoch: s.epoch}
}

func (s *Service) Count() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.byHash)
}
