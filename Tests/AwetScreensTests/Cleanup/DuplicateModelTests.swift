import AwetCore
import Foundation
import Observation
import Testing
@testable import AwetScreens

/// Remembers what it was asked and moves nothing.
@MainActor
@Observable
private final class AskedDuplicates: DuplicateService {
    var files: Loadable<[DuplicateSet]> = .idle
    var photos: Loadable<[DuplicateSet]> = .idle
    let photosAreLimited = false
    private(set) var asked: [URL] = []
    private(set) var kept: Set<URL> = []
    func scanFiles() async {}
    func scanPhotos() async {}
    func cancel() {}
    func trash(_ urls: [URL], keeping kept: Set<URL>) async -> CleanResult {
        asked = urls
        self.kept = kept
        return CleanResult()
    }
}

@MainActor
struct DuplicateModelTests {
    private let service = DemoDuplicates()
    private var found: [DuplicateSet] { service.files.value ?? [] }

    @Test func oneCopyOfEverySetStaysUnticked() {
        let model = DuplicateModel()
        let sets = model.sets(found)
        #expect(model.selected(sets).count == 5)
        for set in sets {
            #expect(!model.isOn(set.keep, in: set))
            model.toggle(set.keep, in: set)
            #expect(!model.isOn(set.keep, in: set))
        }
        #expect(model.bytes(sets) == 9_000_000_000 && model.removable(sets) == 9_000_000_000)
    }

    @Test func choosingAnotherKeeperTicksTheOldOne() {
        let model = DuplicateModel()
        let first = model.sets(found)[0]
        model.keep(first.files[2], in: first)
        let changed = model.sets(found)[0]
        #expect(changed.keep == first.files[2])
        #expect(model.isOn(first.files[0], in: changed) && !model.isOn(first.files[2], in: changed))
    }

    @Test func trashedCopiesLeaveTheListAndTheKeeperRemains() async {
        let model = DuplicateModel()
        let sets = model.sets(found)
        model.toggle(sets[0].files[1], in: sets[0])
        await model.trash(sets, service)
        let left = model.sets(found)
        #expect(left.count == 1)
        #expect(left.first?.files == [sets[0].files[0], sets[0].files[1]])
    }

    @Test func similarPhotosStartUnticked() {
        let model = DuplicateModel()
        model.kind = .photos
        let sets = model.sets(service.photos.value ?? [])
        #expect(sets.count == 3 && model.selected(sets).isEmpty && model.bytes(sets) == 0)
        model.toggle(sets[0].files[1], in: sets[0])
        #expect(model.selected(sets) == [sets[0].files[1]])
    }

    @Test func choosingAnotherStarTicksNoPhoto() {
        let model = DuplicateModel()
        model.kind = .photos
        let first = model.sets(service.photos.value ?? [])[0]
        model.keep(first.files[2], in: first)
        let changed = model.sets(service.photos.value ?? [])
        #expect(changed[0].keep == first.files[2] && model.selected(changed).isEmpty)
    }

    @Test func theChosenCopyIsNamedToTheService() async {
        let model = DuplicateModel(), service = AskedDuplicates()
        let first = model.sets(found)[0]
        model.keep(first.files[2], in: first)
        let sets = model.sets(found)
        await model.trash(sets, service)
        #expect(service.kept == Set(sets.map(\.keep)) && service.kept.contains(first.files[2]))
        #expect(service.asked.contains(first.files[0]) && !service.asked.contains(first.files[2]))
    }

    @Test func aPhotoScanKeepsTheChoicesForFiles() {
        let model = DuplicateModel()
        let first = model.sets(found)[0]
        model.keep(first.files[2], in: first)
        model.toggle(first.files[1], in: model.sets(found)[0])
        let chosen = model.selected(model.sets(found))
        model.kind = .photos
        model.forget()
        model.kind = .files
        #expect(model.sets(found)[0].keep == first.files[2])
        #expect(model.selected(model.sets(found)) == chosen)
        model.forget()
        #expect(model.sets(found)[0].keep == first.files[0])
    }
}
