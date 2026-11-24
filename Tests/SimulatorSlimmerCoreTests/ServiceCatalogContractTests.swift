import Foundation
import Testing

@testable import SimulatorSlimmerCore

@Suite("服务目录契约")
struct ServiceCatalogContractTests {
  @Test("目录可按公开领域模型解码")
  func catalogDecodesWithPublicDomainTypes() throws {
    let catalog = try loadCatalog()

    #expect(catalog.schemaVersion == 1)
    #expect(catalog.supportedRuntimeVersions == ["26.3.1", "26.5", "27.0", "27.2"])
    #expect(catalog.categories.count == 15)
    #expect(catalog.services.count == 182)
    #expect(catalog.categories.allSatisfy { containsHanCharacter($0.name) })
    #expect(catalog.categories.allSatisfy { containsHanCharacter($0.summary) })
    #expect(
      Dictionary(
        uniqueKeysWithValues: catalog.categories.compactMap { category in
          category.approximateIdleMemoryMB.map { (category.id, $0) }
        }
      ) == [
        "widgets": 500,
        "siri": 210,
        "search": 45,
        "icloud": 90,
        "store": 50,
        "pim": 85,
        "web": 50,
        "family": 65,
        "health": 100,
        "photos": 65,
        "apps": 80,
        "messaging": 65,
        "connectivity": 70,
        "telemetry": 100,
        "other": 200,
      ]
    )
    #expect(catalog.services.allSatisfy { containsHanCharacter($0.name) })
    #expect(catalog.services.allSatisfy { containsHanCharacter($0.impact) })
  }

  @Test("分类、服务 ID 和 launchd label 全局唯一")
  func identifiersAndLabelsAreUnique() throws {
    let catalog = try loadCatalog()
    let categoryIDs = catalog.categories.map(\.id)
    let serviceIDs = catalog.services.map(\.id)
    let labels = catalog.services.map(\.label)

    #expect(Set(categoryIDs).count == categoryIDs.count)
    #expect(Set(serviceIDs).count == serviceIDs.count)
    #expect(Set(labels).count == labels.count)

    let knownCategoryIDs = Set(categoryIDs)
    for service in catalog.services {
      #expect(knownCategoryIDs.contains(service.categoryID))
      #expect(!service.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      #expect(!service.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
  }

  @Test("推荐方案保留常用能力且极致方案覆盖全部可精简服务")
  func profilesFollowCapabilityPolicy() throws {
    let catalog = try loadCatalog()
    let recommended = labels(for: .recommended, in: catalog.services)
    let extreme = labels(for: .extreme, in: catalog.services)
    let mutable = catalog.services.filter {
      !$0.alwaysEnabled && $0.risk != .protected
    }

    #expect(recommended.count == 150)
    #expect(extreme.count == 181)
    #expect(recommended.isSubset(of: extreme))
    #expect(extreme == Set(mutable.map(\.label)))

    let recommendedKeptCategoryIDs: Set<String> = [
      "store",
      "web",
      "photos",
    ]
    let recommendedKeptLabels: Set<String> = [
      "com.apple.devicecheckd",
      "com.apple.DeviceConfigurationAgent",
      "com.apple.deviceconfigurationd",
    ]
    for service in catalog.services {
      if service.alwaysEnabled || service.risk == .protected {
        #expect(service.profiles.isEmpty)
      } else {
        #expect(service.profiles.contains(.extreme))
        let shouldRemainEnabled =
          recommendedKeptCategoryIDs.contains(service.categoryID)
          || recommendedKeptLabels.contains(service.label)
        #expect(service.profiles.contains(.recommended) == !shouldRemainEnabled)
      }
      #expect(!service.profiles.contains(.custom))
      #expect(!service.profiles.contains(.enableAllServices))
    }
  }

  @Test("必须开启服务隐藏在可精简集合之外")
  func alwaysEnabledServicesAreProtected() throws {
    let catalog = try loadCatalog()
    let protectedServices = catalog.services.filter(\.alwaysEnabled)
    let protectedLabels = Set(protectedServices.map(\.label))
    let optimizationCandidates = catalog.services.filter {
      !$0.alwaysEnabled && $0.risk != .protected
    }

    #expect(protectedLabels == ["com.apple.sharingd"])
    #expect(optimizationCandidates.count == 181)
    #expect(!catalog.services.contains { $0.label == "com.apple.SpringBoard" })
    #expect(!catalog.services.contains { $0.label == "com.apple.backboardd" })

    for service in catalog.services {
      if service.alwaysEnabled {
        #expect(service.risk == .protected)
        #expect(service.profiles.isEmpty)
      }
      if service.risk == .protected {
        #expect(service.alwaysEnabled)
      }
    }
  }

  @Test("已知会阻塞模拟器的服务永不进入目录")
  func deadlockProneServicesAreNeverManaged() throws {
    let catalog = try loadCatalog()
    let labels = Set(catalog.services.map(\.label))
    let forbiddenLabels: Set<String> = [
      "com.apple.nanoregistryd",
      "com.apple.nanoregistrylaunchd",
      "com.apple.nanoprefsyncd.2",
      "com.apple.nanotimekitcompaniond",
      "com.apple.nanobackupd",
      "com.apple.sleepd",
      "com.apple.appprotectiond",
      "com.apple.ManagedSettingsAgent",
      "com.apple.managedconfiguration.profiled",
      "com.apple.mobiletimerd",
      "com.apple.routined",
      "com.apple.biomed",
      "com.apple.biomesyncd",
      "com.apple.dmd",
      "com.apple.donotdisturbd",
    ]

    #expect(labels.isDisjoint(with: forbiddenLabels))
  }

  @Test("规则保留最低版本并仅限制已缺失服务的最高版本")
  func everyServiceHasAnExplicitRuntimeRange() throws {
    let catalog = try loadCatalog()

    let introducedIn27: Set<String> = [
      "com.apple.GenerativeFunctions.agentstored",
      "com.apple.imageplaygroundd",
      "com.apple.speechmaintenanced",
      "com.apple.textcontextd",
      "com.apple.hybridsearchd",
      "com.apple.cksharingmanagementd",
      "com.apple.guidedbrowsingd",
      "com.apple.shazameventsd",
      "com.apple.messagesescrowd",
      "com.apple.DeviceConfigurationAgent",
      "com.apple.deviceconfigurationd",
    ]
    let removedIn27: Set<String> = [
      "com.apple.appleidsetupd",
      "com.apple.askpermissiond",
      "com.apple.speechmodeltrainingd",
    ]

    for service in catalog.services {
      let minimum = try #require(service.minimumRuntimeMajor)
      #expect(minimum == (introducedIn27.contains(service.label) ? 27 : 26))
      #expect(service.maximumRuntimeMajor == (removedIn27.contains(service.label) ? 26 : nil))
    }
  }

  private func loadCatalog() throws -> CatalogDocument {
    let testDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let repositoryRoot =
      testDirectory
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let url =
      repositoryRoot
      .appendingPathComponent("Sources", isDirectory: true)
      .appendingPathComponent("SimulatorSlimmerCore", isDirectory: true)
      .appendingPathComponent("Resources", isDirectory: true)
      .appendingPathComponent("ServiceCatalog.json", isDirectory: false)

    return try JSONDecoder().decode(
      CatalogDocument.self,
      from: Data(contentsOf: url)
    )
  }

  private func labels(
    for profile: OptimizationProfile,
    in services: [ManagedService]
  ) -> Set<String> {
    Set(
      services
        .filter { $0.profiles.contains(profile) }
        .map(\.label)
    )
  }

  private func containsHanCharacter(_ value: String) -> Bool {
    value.unicodeScalars.contains {
      (0x3400...0x4DBF).contains($0.value)
        || (0x4E00...0x9FFF).contains($0.value)
    }
  }
}

private struct CatalogDocument: Decodable {
  let schemaVersion: Int
  let supportedRuntimeVersions: Set<String>
  let categories: [ServiceCategory]
  let services: [ManagedService]
}
