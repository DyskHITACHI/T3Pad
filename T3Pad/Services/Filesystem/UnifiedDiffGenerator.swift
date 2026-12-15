import Foundation

enum UnifiedDiffGenerator {
    static func generate(
        path: String,
        original: String,
        updated: String
    ) -> FileDiff {
        if original == updated {
            return FileDiff(
                relativePath: path,
                unifiedDiff: "",
                additions: 0,
                deletions: 0,
                isNewFile: false,
                isDeletedFile: false
            )
        }

        let oldLines = original.isEmpty ? [] : original.components(separatedBy: "\n")
        let newLines = updated.isEmpty ? [] : updated.components(separatedBy: "\n")

        let isNew = original.isEmpty && !updated.isEmpty
        let isDeleted = !original.isEmpty && updated.isEmpty

        let diff = newLines.difference(from: oldLines)
        var removedIndices = Set<Int>()
        var insertedMap: [Int: String] = [:]

        for change in diff {
            switch change {
            case .remove(let offset, _, _):
                removedIndices.insert(offset)
            case .insert(let offset, let element, _):
                insertedMap[offset] = element
            }
        }

        var output: [String] = []
        output.append("--- a/\(path)")
        output.append("+++ b/\(path)")
        output.append("@@ -1,\(oldLines.count) +1,\(newLines.count) @@")

        var additions = 0
        var deletions = 0

        if isNew {
            for line in newLines {
                output.append("+\(line)")
                additions += 1
            }
        } else if isDeleted {
            for line in oldLines {
                output.append("-\(line)")
                deletions += 1
            }
        } else {
            var oldIdx = 0
            var newIdx = 0
            while oldIdx < oldLines.count || newIdx < newLines.count {
                if oldIdx < oldLines.count && removedIndices.contains(oldIdx) {
                    output.append("-\(oldLines[oldIdx])")
                    deletions += 1
                    oldIdx += 1
                } else if newIdx < newLines.count && insertedMap[newIdx] != nil {
                    output.append("+\(newLines[newIdx])")
                    additions += 1
                    newIdx += 1
                } else {
                    if oldIdx < oldLines.count {
                        output.append(" \(oldLines[oldIdx])")
                    }
                    oldIdx += 1
                    newIdx += 1
                }
            }
        }

        return FileDiff(
            relativePath: path,
            unifiedDiff: output.joined(separator: "\n"),
            additions: additions,
            deletions: deletions,
            isNewFile: isNew,
            isDeletedFile: isDeleted
        )
    }
}
