package store

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"

	bolt "go.etcd.io/bbolt"
)

var bucketFiles = []byte("files")
var bucketChunks = []byte("chunks")

type FileState struct {
	BatchID    string `json:"batchId"`
	FileID     string `json:"fileId"`
	FileName   string `json:"fileName"`
	Size       int64  `json:"size"`
	SHA256     string `json:"sha256"`
	ChunkSize  int    `json:"chunkSize"`
	ChunkCount int    `json:"chunkCount"`
	FinalPath  string `json:"finalPath"`
	PartDir    string `json:"partDir"`
	Completed  bool   `json:"completed"`
}

type ChunkStore struct {
	mu   sync.RWMutex
	db   *bolt.DB
	root string
}

func Open(root string) (*ChunkStore, error) {
	_ = os.MkdirAll(root, 0o755)
	dbPath := filepath.Join(root, ".photomate_v2.bolt")
	db, err := bolt.Open(dbPath, 0o600, nil)
	if err != nil {
		return nil, err
	}
	err = db.Update(func(tx *bolt.Tx) error {
		_, e1 := tx.CreateBucketIfNotExists(bucketFiles)
		_, e2 := tx.CreateBucketIfNotExists(bucketChunks)
		if e1 != nil {
			return e1
		}
		return e2
	})
	if err != nil {
		_ = db.Close()
		return nil, err
	}
	return &ChunkStore{db: db, root: root}, nil
}

func (s *ChunkStore) Close() error {
	if s.db == nil {
		return nil
	}
	return s.db.Close()
}

func fileKey(batchID, fileID string) []byte {
	return []byte(batchID + ":" + fileID)
}

func chunkKey(batchID, fileID string, index int) []byte {
	return []byte(fmt.Sprintf("%s:%s:%d", batchID, fileID, index))
}

func (s *ChunkStore) SaveFile(st FileState) error {
	return s.SaveFiles([]FileState{st})
}

func (s *ChunkStore) SaveFiles(states []FileState) error {
	if len(states) == 0 {
		return nil
	}
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketFiles)
		for _, st := range states {
			data, err := json.Marshal(st)
			if err != nil {
				return err
			}
			if err := b.Put(fileKey(st.BatchID, st.FileID), data); err != nil {
				return err
			}
		}
		return nil
	})
}

func (s *ChunkStore) GetFile(batchID, fileID string) (FileState, bool) {
	var st FileState
	err := s.db.View(func(tx *bolt.Tx) error {
		v := tx.Bucket(bucketFiles).Get(fileKey(batchID, fileID))
		if v == nil {
			return fmt.Errorf("missing")
		}
		return json.Unmarshal(v, &st)
	})
	return st, err == nil
}

func (s *ChunkStore) MarkChunk(batchID, fileID string, index int) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		return tx.Bucket(bucketChunks).Put(chunkKey(batchID, fileID, index), []byte{1})
	})
}

func (s *ChunkStore) HasChunk(batchID, fileID string, index int) bool {
	ok := false
	_ = s.db.View(func(tx *bolt.Tx) error {
		ok = tx.Bucket(bucketChunks).Get(chunkKey(batchID, fileID, index)) != nil
		return nil
	})
	return ok
}

func (s *ChunkStore) MissingChunks(batchID, fileID string, chunkCount int) []int {
	st, ok := s.GetFile(batchID, fileID)
	if ok && st.Completed {
		return nil
	}
	var missing []int
	for i := 0; i < chunkCount; i++ {
		if !s.HasChunk(batchID, fileID, i) {
			missing = append(missing, i)
		}
	}
	// 分片标记齐全但最终文件不存在：当作全部缺失，迫使重传（避免手机误判已完成）
	if ok && !st.Completed && len(missing) == 0 && st.FinalPath != "" {
		if _, err := os.Stat(st.FinalPath); err != nil {
			_ = s.ClearChunks(batchID, fileID, chunkCount)
			for i := 0; i < chunkCount; i++ {
				missing = append(missing, i)
			}
		}
	}
	return missing
}

// ClearChunks 清除某文件全部分片标记与磁盘 .part，合并失败后允许重传
func (s *ChunkStore) ClearChunks(batchID, fileID string, chunkCount int) error {
	partDir := filepath.Join(s.root, ".parts", batchID, fileID)
	_ = os.RemoveAll(partDir)
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketChunks)
		for i := 0; i < chunkCount; i++ {
			_ = b.Delete(chunkKey(batchID, fileID, i))
		}
		return nil
	})
}

func (s *ChunkStore) PartPath(batchID, fileID string, index int) string {
	dir := filepath.Join(s.root, ".parts", batchID, fileID)
	_ = os.MkdirAll(dir, 0o755)
	return filepath.Join(dir, fmt.Sprintf("%06d.part", index))
}

// CleanupBatchForce 强制删除整批分片（用户取消传输时使用）。
func (s *ChunkStore) CleanupBatchForce(batchID string) {
	partRoot := filepath.Join(s.root, ".parts", batchID)
	_ = os.RemoveAll(partRoot)
	s.deleteBatchBoltKeys(batchID)
}

// CleanupBatch 兼容旧名：强制清理（取消传输）。
func (s *ChunkStore) CleanupBatch(batchID string) {
	s.CleanupBatchForce(batchID)
}

// CleanupBatchMergedOnly 整批结束后只清理已确认合并落盘的分片；未合并禁止删除。
func (s *ChunkStore) CleanupBatchMergedOnly(batchID string) int {
	batchPath := filepath.Join(s.root, ".parts", batchID)
	files, err := os.ReadDir(batchPath)
	if err != nil {
		return 0
	}
	removed := 0
	left := 0
	for _, fileEnt := range files {
		if !fileEnt.IsDir() {
			continue
		}
		fileID := fileEnt.Name()
		partDir := filepath.Join(batchPath, fileID)
		if !s.canSafelyRemoveParts(batchID, fileID) {
			left++
			continue
		}
		_ = os.RemoveAll(partDir)
		s.deleteFileBoltKeys(batchID, fileID)
		removed++
	}
	if left == 0 {
		_ = os.RemoveAll(batchPath)
		s.deleteBatchBoltKeys(batchID)
	}
	return removed
}

const stalePartsMaxAge = 3 * 24 * time.Hour

// CleanupStaleParts 启动时清理：
// 1) 已确认合并落盘的分片；
// 2) 超过 3 天仍未合并的分片（含无状态孤儿），避免长期占盘。
// 未满 3 天且未合并的分片一律保留。
func (s *ChunkStore) CleanupStaleParts() int {
	partsRoot := filepath.Join(s.root, ".parts")
	entries, err := os.ReadDir(partsRoot)
	if err != nil {
		return 0
	}
	now := time.Now()
	removed := 0
	for _, batchEnt := range entries {
		if !batchEnt.IsDir() {
			continue
		}
		batchID := batchEnt.Name()
		batchPath := filepath.Join(partsRoot, batchID)
		files, err := os.ReadDir(batchPath)
		if err != nil {
			continue
		}
		left := 0
		for _, fileEnt := range files {
			if !fileEnt.IsDir() {
				continue
			}
			fileID := fileEnt.Name()
			partDir := filepath.Join(batchPath, fileID)
			merged := s.canSafelyRemoveParts(batchID, fileID)
			stale := !merged && s.partDirOlderThan(partDir, now.Add(-stalePartsMaxAge))
			if !merged && !stale {
				left++
				continue
			}
			_ = os.RemoveAll(partDir)
			if merged || stale {
				s.deleteFileBoltKeys(batchID, fileID)
			}
			removed++
		}
		if left == 0 {
			_ = os.RemoveAll(batchPath)
		}
	}
	return removed
}

// canSafelyRemoveParts 仅当已确认最终文件落盘时才允许删除 .parts。
func (s *ChunkStore) canSafelyRemoveParts(batchID, fileID string) bool {
	st, ok := s.GetFile(batchID, fileID)
	if !ok {
		return false
	}
	if st.FinalPath == "" {
		return st.Completed
	}
	fi, err := os.Stat(st.FinalPath)
	if err != nil {
		return false
	}
	if st.Size > 0 && fi.Size() != st.Size {
		return false
	}
	if !st.Completed {
		st.Completed = true
		_ = s.SaveFile(st)
	}
	return true
}

func (s *ChunkStore) partDirOlderThan(partDir string, cutoff time.Time) bool {
	info, err := os.Stat(partDir)
	if err != nil {
		return false
	}
	mtime := info.ModTime()
	entries, err := os.ReadDir(partDir)
	if err == nil {
		for _, e := range entries {
			fi, err := e.Info()
			if err != nil {
				continue
			}
			if fi.ModTime().After(mtime) {
				mtime = fi.ModTime()
			}
		}
	}
	return mtime.Before(cutoff)
}

func (s *ChunkStore) deleteFileBoltKeys(batchID, fileID string) {
	_ = s.db.Update(func(tx *bolt.Tx) error {
		if b := tx.Bucket(bucketFiles); b != nil {
			_ = b.Delete(fileKey(batchID, fileID))
		}
		if b := tx.Bucket(bucketChunks); b != nil {
			prefix := fmt.Sprintf("%s:%s:", batchID, fileID)
			var keys [][]byte
			_ = b.ForEach(func(k, _ []byte) error {
				if len(k) >= len(prefix) && string(k[:len(prefix)]) == prefix {
					keys = append(keys, append([]byte(nil), k...))
				}
				return nil
			})
			for _, k := range keys {
				_ = b.Delete(k)
			}
		}
		return nil
	})
}

func (s *ChunkStore) deleteBatchBoltKeys(batchID string) {
	prefix := batchID + ":"
	_ = s.db.Update(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{bucketFiles, bucketChunks} {
			b := tx.Bucket(name)
			if b == nil {
				continue
			}
			var keys [][]byte
			_ = b.ForEach(func(k, _ []byte) error {
				if len(k) >= len(prefix) && string(k[:len(prefix)]) == prefix {
					keys = append(keys, append([]byte(nil), k...))
				}
				return nil
			})
			for _, k := range keys {
				_ = b.Delete(k)
			}
		}
		return nil
	})
}
