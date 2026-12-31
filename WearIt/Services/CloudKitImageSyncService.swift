import Foundation
import CloudKit
import os

@MainActor
final class CloudKitImageSyncService {
    static let shared = CloudKitImageSyncService()

    /// nil in the free build: `CKContainer.default()` traps without the iCloud entitlement.
    private let database: CKDatabase? = AppCapabilities.iCloud ? CKContainer.default().privateCloudDatabase : nil
    private let logger = Logger(subsystem: "WearIt", category: "CloudKitImages")

    private var inFlightUploads: Set<String> = []
    private var activeUploadPaths: [UUID: String] = [:]
    private var pendingUploadPaths: [UUID: String] = [:]
    private var inFlightDownloads: Set<String> = []

    private init() {}

    func enqueueUpload(garmentID: UUID, imagePath: String?) {
        guard let imagePath, let database else { return }
        let recordName = recordName(for: garmentID)
        if inFlightUploads.contains(recordName) {
            if activeUploadPaths[garmentID] != imagePath {
                pendingUploadPaths[garmentID] = imagePath
            } else {
                // The newest selection is already uploading; discard an older queued choice.
                pendingUploadPaths.removeValue(forKey: garmentID)
            }
            return
        }
        inFlightUploads.insert(recordName)
        activeUploadPaths[garmentID] = imagePath

        Task.detached(priority: .utility) { [database] in
            defer {
                Task { @MainActor in
                    CloudKitImageSyncService.shared.finishUpload(garmentID: garmentID, recordName: recordName)
                }
            }

            guard let fileURL = ImageStore.absoluteURL(path: imagePath),
                  FileManager.default.fileExists(atPath: fileURL.path) else {
                return
            }

            let recordID = CKRecord.ID(recordName: recordName)
            let record = CKRecord(recordType: "GarmentImage", recordID: recordID)
            record["image"] = CKAsset(fileURL: fileURL)

            do {
                // Replacing the cover updates the asset even when this record already exists.
                let result = try await database.modifyRecords(
                    saving: [record], deleting: [], savePolicy: .changedKeys
                )
                if let saved = result.saveResults[recordID] { _ = try saved.get() }
                #if DEBUG
                await MainActor.run {
                    CloudKitImageSyncService.shared.logger.debug("Uploaded image asset for \(recordName, privacy: .private)")
                }
                #endif
            } catch {
                #if DEBUG
                await MainActor.run {
                    CloudKitImageSyncService.shared.logger.debug("Image upload failed for \(recordName, privacy: .private): \(error.localizedDescription, privacy: .private)")
                }
                #endif
            }
        }
    }

    private func finishUpload(garmentID: UUID, recordName: String) {
        inFlightUploads.remove(recordName)
        activeUploadPaths.removeValue(forKey: garmentID)
        if let path = pendingUploadPaths.removeValue(forKey: garmentID) {
            enqueueUpload(garmentID: garmentID, imagePath: path)
        }
    }

    /// Downloads a garment's main photo when this device doesn't have it yet.
    func ensureLocalMainImage(for garment: Garment) {
        ensureLocalMainImage(
            garmentID: garment.id,
            imagePath: garment.imagePath,
            thumbnailPath: garment.thumbnailPath,
            updateThumbnail: { newPath in
                if let newPath { garment.thumbnailPath = newPath }
            }
        )
    }

    func ensureLocalMainImage(
        garmentID: UUID,
        imagePath: String?,
        thumbnailPath: String?,
        updateThumbnail: @escaping (String?) -> Void = { _ in }
    ) {
        guard let imagePath, let database else { return }
        guard !ImageStore.fileExists(path: imagePath) else { return }

        let recordName = recordName(for: garmentID)
        guard !inFlightDownloads.contains(recordName) else { return }
        inFlightDownloads.insert(recordName)

        Task.detached(priority: .utility) { [database] in
            defer {
                Task { @MainActor in
                    CloudKitImageSyncService.shared.inFlightDownloads.remove(recordName)
                }
            }

            let recordID = CKRecord.ID(recordName: recordName)
            do {
                let record = try await database.record(for: recordID)
                guard let asset = record["image"] as? CKAsset,
                      let url = asset.fileURL else { return }

                let data = try Data(contentsOf: url)
                guard ImageStore.write(data: data, toRelativePath: imagePath) else { return }

                let thumbExists = thumbnailPath.map { ImageStore.fileExists(path: $0) } ?? false
                if !thumbExists {
                    let newThumb = ImageStore.generateAndSaveThumbnail(
                        for: imagePath,
                        maxPixelSize: ImageStore.thumbnailMaxPixelSize
                    )
                    await MainActor.run {
                        updateThumbnail(newThumb)
                    }
                }

                #if DEBUG
                await MainActor.run {
                    CloudKitImageSyncService.shared.logger.debug("Downloaded image asset for \(recordName, privacy: .private)")
                }
                #endif
            } catch {
                #if DEBUG
                await MainActor.run {
                    CloudKitImageSyncService.shared.logger.debug("Image download failed for \(recordName, privacy: .private): \(error.localizedDescription, privacy: .private)")
                }
                #endif
            }
        }
    }

    /// Deletes the garments' photo records from the user's iCloud ("delete all my data").
    func deleteImages(garmentIDs: [UUID]) async {
        for id in garmentIDs { pendingUploadPaths.removeValue(forKey: id) }
        guard let database else { return }
        let ids = garmentIDs.map { CKRecord.ID(recordName: recordName(for: $0)) }
        // CloudKit takes at most 400 records per request.
        for start in stride(from: 0, to: ids.count, by: 400) {
            let batch = Array(ids[start..<min(start + 400, ids.count)])
            do {
                _ = try await database.modifyRecords(saving: [], deleting: batch)
            } catch {
                logger.error("Image record delete failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func recordName(for garmentID: UUID) -> String {
        "garment-\(garmentID.uuidString)-main"
    }
}
