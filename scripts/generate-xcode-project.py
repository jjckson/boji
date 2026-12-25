"""Generate the dependency-free native iOS project; source files stay ordinary Swift."""
from pathlib import Path
import hashlib
import json
import os

root = Path(__file__).resolve().parents[1]
ios = root / "ios"
project = ios / "Boji.xcodeproj"
project.mkdir(parents=True, exist_ok=True)
def uid(name):
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def quote(value):
    return json.dumps(value, ensure_ascii=False)
objects = []
def obj(name, text):
    objects.append(f"{uid(name)} = {{ {text} }};")
    return uid(name)
sources = sorted((ios / "Boji").glob("*.swift"))
app_refs, app_builds = [], []
for f in sources:
    ref = obj("ref" + f.name, f"isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {quote(f.name)}; sourceTree = \"<group>\";")
    app_refs.append(ref)
    app_builds.append(obj("build" + f.name, f"isa = PBXBuildFile; fileRef = {ref};"))
shared_ref = obj("refWorkoutActivity.swift", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = WorkoutActivity.swift; sourceTree = "<group>";')
app_builds.append(obj("buildWorkoutActivity.swift", f"isa = PBXBuildFile; fileRef = {shared_ref};"))
widget_source_ref = obj("refBojiWidgets.swift", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = BojiWidgets.swift; sourceTree = "<group>";')
widget_info_ref = obj("refWidgetInfo", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>";')
widget_privacy_ref = obj("refWidgetPrivacy", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = PrivacyInfo.xcprivacy; sourceTree = "<group>";')
widget_privacy_build = obj("widgetPrivacyBuild", f"isa = PBXBuildFile; fileRef = {widget_privacy_ref};")
widget_builds = [obj("widgetBuildBojiWidgets.swift", f"isa = PBXBuildFile; fileRef = {widget_source_ref};"),
                 obj("widgetBuildWorkoutActivity.swift", f"isa = PBXBuildFile; fileRef = {shared_ref};")]
watch_refs, watch_builds = [], []
for f in sorted((ios / "BojiWatch").glob("*.swift")):
    ref = obj("watchRef" + f.name, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {quote(f.name)}; sourceTree = "<group>";')
    watch_refs.append(ref)
    watch_builds.append(obj("watchBuild" + f.name, f"isa = PBXBuildFile; fileRef = {ref};"))
for name in ["Info.plist", "BojiWatch.entitlements", "PrivacyInfo.xcprivacy"]:
    watch_refs.append(obj("watchRef" + name, f'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = {quote(name)}; sourceTree = "<group>";'))
watch_assets_ref = obj("watchAssetsRef", 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>";')
watch_refs.append(watch_assets_ref)
watch_assets_build = obj("watchAssetsBuild", f"isa = PBXBuildFile; fileRef = {watch_assets_ref};")
wire_ref = obj("watchWireRef", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = WatchWorkoutMessage.swift; sourceTree = "<group>";')
app_builds.append(obj("appWatchWireBuild", f"isa = PBXBuildFile; fileRef = {wire_ref};"))
watch_builds.append(obj("watchWireBuild", f"isa = PBXBuildFile; fileRef = {wire_ref};"))
watch_privacy_build = obj("watchPrivacyBuild", f"isa = PBXBuildFile; fileRef = {uid('watchRefPrivacyInfo.xcprivacy')};")
resources = []
catalog_ref = obj("exerciseCatalogRef", 'isa = PBXFileReference; lastKnownFileType = text.json; name = exercises.json; path = ../../shared/exercises.json; sourceTree = "<group>";')
app_refs.append(catalog_ref)
resources.append(obj("exerciseCatalogBuild", f"isa = PBXBuildFile; fileRef = {catalog_ref};"))
entitlements_ref = obj("refBoji.entitlements", 'isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = Boji.entitlements; sourceTree = "<group>";')
app_refs.append(entitlements_ref)
for name, filetype in [("Assets.xcassets", "folder.assetcatalog"), ("PrivacyInfo.xcprivacy", "text.xml"), ("ExerciseVectors", "folder")]:
    ref = obj("ref" + name, f"isa = PBXFileReference; lastKnownFileType = {filetype}; path = {quote(name)}; sourceTree = \"<group>\";")
    app_refs.append(ref)
    if name != "ExerciseVectors":
        resources.append(obj("build" + name, f"isa = PBXBuildFile; fileRef = {ref};"))
app_refs.append(obj("refInfo", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>";'))
test_ref = obj("testRef", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = BojiUITests.swift; sourceTree = "<group>";')
test_build = obj("testBuild", f"isa = PBXBuildFile; fileRef = {test_ref};")
validation_file = ios / "BojiUITests/ValidationConnection.json"
if not validation_file.exists():
    validation_file.write_text('{"baseURL":"http://localhost:8789","code":""}')
validation_ref = obj("validationRef", 'isa = PBXFileReference; lastKnownFileType = text.json; path = ValidationConnection.json; sourceTree = "<group>";')
validation_build = obj("validationBuild", f"isa = PBXBuildFile; fileRef = {validation_ref};")
app_product = obj("appProduct", 'isa = PBXFileReference; explicitFileType = wrapper.application; path = Boji.app; sourceTree = BUILT_PRODUCTS_DIR;')
widget_product = obj("widgetProduct", 'isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; path = BojiWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR;')
watch_product = obj("watchProduct", 'isa = PBXFileReference; explicitFileType = wrapper.application; path = BojiWatch.app; sourceTree = BUILT_PRODUCTS_DIR;')
test_product = obj("testProduct", 'isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = BojiUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
def refs(items):
    return "(" + ",".join(items) + ",)"
app_group = obj("appGroup", f'isa = PBXGroup; children = {refs(app_refs)}; path = Boji; sourceTree = "<group>";')
test_group = obj("testGroup", f'isa = PBXGroup; children = ({test_ref},{validation_ref},); path = BojiUITests; sourceTree = "<group>";')
shared_group = obj("sharedGroup", f'isa = PBXGroup; children = ({shared_ref},{wire_ref},); path = Shared; sourceTree = "<group>";')
widget_group = obj("widgetGroup", f'isa = PBXGroup; children = ({widget_source_ref},{widget_info_ref},{widget_privacy_ref},); path = BojiWidgets; sourceTree = "<group>";')
watch_group = obj("watchGroup", f'isa = PBXGroup; children = {refs(watch_refs)}; path = BojiWatch; sourceTree = "<group>";')
products = obj("products", f'isa = PBXGroup; children = ({app_product},{widget_product},{watch_product},{test_product},); name = Products; sourceTree = "<group>";')
main_group = obj("mainGroup", f'isa = PBXGroup; children = ({app_group},{shared_group},{widget_group},{watch_group},{test_group},{products},); sourceTree = "<group>";')
def phase(name, type_, files):
    return obj(name, f"isa = {type_}; buildActionMask = 2147483647; files = {refs(files) if files else '()'}; runOnlyForDeploymentPostprocessing = 0;")
app_sources = phase("appSources", "PBXSourcesBuildPhase", app_builds)
app_frameworks = phase("appFrameworks", "PBXFrameworksBuildPhase", [])
app_resources = phase("appResources", "PBXResourcesBuildPhase", resources)
pack_script = '/usr/bin/python3 "$SCRIPT_INPUT_FILE_0" "$SCRIPT_INPUT_FILE_1" "$SCRIPT_OUTPUT_FILE_0"'
app_vectors = obj("packExerciseVectors", f'isa = PBXShellScriptBuildPhase; name = "Pack Exercise Drawings"; buildActionMask = 2147483647; alwaysOutOfDate = 1; files = (); inputPaths = ("$(SRCROOT)/Boji/pack-exercise-vectors.py", "$(SRCROOT)/Boji/ExerciseVectors",); outputPaths = ("$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/ExerciseVectors.plist",); shellPath = /bin/sh; shellScript = {quote(pack_script)}; runOnlyForDeploymentPostprocessing = 0;')
widget_embed = obj("widgetEmbedBuild", f"isa = PBXBuildFile; fileRef = {widget_product}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }};")
app_embed = obj("appEmbedExtensions", f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = ({widget_embed},); name = "Embed Foundation Extensions"; runOnlyForDeploymentPostprocessing = 0;')
watch_embed = obj("watchEmbedBuild", f"isa = PBXBuildFile; fileRef = {watch_product}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }};")
app_embed_watch = obj("appEmbedWatch", f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = "$(CONTENTS_FOLDER_PATH)/Watch"; dstSubfolderSpec = 16; files = ({watch_embed},); name = "Embed Watch Content"; runOnlyForDeploymentPostprocessing = 0;')
watch_sources = phase("watchSources", "PBXSourcesBuildPhase", watch_builds)
watch_frameworks = phase("watchFrameworks", "PBXFrameworksBuildPhase", [])
watch_resources = phase("watchResources", "PBXResourcesBuildPhase", [watch_privacy_build, watch_assets_build])
widget_sources = phase("widgetSources", "PBXSourcesBuildPhase", widget_builds)
widget_frameworks = phase("widgetFrameworks", "PBXFrameworksBuildPhase", [])
widget_resources = phase("widgetResources", "PBXResourcesBuildPhase", [widget_privacy_build])
test_sources = phase("testSources", "PBXSourcesBuildPhase", [test_build])
test_frameworks = phase("testFrameworks", "PBXFrameworksBuildPhase", [])
test_resources = phase("testResources", "PBXResourcesBuildPhase", [validation_build])
def configs(name, extra):
    config_ids = []
    for mode in ["Debug", "Release"]:
        settings = dict(
            CLANG_ENABLE_MODULES="YES", CLANG_ENABLE_OBJC_ARC="YES", GCC_C_LANGUAGE_STANDARD="gnu17",
            SWIFT_VERSION="5.0", IPHONEOS_DEPLOYMENT_TARGET="18.0", SDKROOT="iphoneos",
            DEBUG_INFORMATION_FORMAT="dwarf" if mode == "Debug" else "dwarf-with-dsym",
            SWIFT_OPTIMIZATION_LEVEL="-Onone" if mode == "Debug" else "-O",
            SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG" if mode == "Debug" else "",
            ENABLE_TESTABILITY="YES" if mode == "Debug" else "NO",
            ONLY_ACTIVE_ARCH="YES" if mode == "Debug" else "NO"
        )
        settings.update(extra)
        if name == "app" and mode == "Release":
            settings.update(SWIFT_OPTIMIZATION_LEVEL="-Osize", SWIFT_COMPILATION_MODE="wholemodule")
        content = " ".join(f"{key} = {quote(value)};" for key, value in settings.items())
        config_ids.append(obj(name + mode, f"isa = XCBuildConfiguration; buildSettings = {{ {content} }}; name = {mode};"))
    return obj(name + "Configs", f"isa = XCConfigurationList; buildConfigurations = {refs(config_ids)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
project_configs = configs("project", {})
common = dict(DEVELOPMENT_TEAM=os.environ.get("BOJI_DEVELOPMENT_TEAM", ""), CODE_SIGN_STYLE="Automatic", TARGETED_DEVICE_FAMILY="1",
              SUPPORTED_PLATFORMS="iphoneos iphonesimulator", PRODUCT_NAME="$(TARGET_NAME)", CURRENT_PROJECT_VERSION="1",
              MARKETING_VERSION="0.1.0", LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks")
app_configs = configs("app", dict(common, PRODUCT_BUNDLE_IDENTIFIER="com.jakksey.boji.fitness",
                          INFOPLIST_FILE="Boji/Info.plist", ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon", GENERATE_INFOPLIST_FILE="NO",
                          CODE_SIGN_ENTITLEMENTS="Boji/Boji.entitlements"))
widget_configs = configs("widget", dict(common, PRODUCT_BUNDLE_IDENTIFIER="com.jakksey.boji.fitness.widgets",
                              INFOPLIST_FILE="BojiWidgets/Info.plist", GENERATE_INFOPLIST_FILE="NO", SKIP_INSTALL="YES",
                              LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"))
watch_configs = configs("watch", dict(common, PRODUCT_BUNDLE_IDENTIFIER="com.jakksey.boji.fitness.watchkitapp",
                              SDKROOT="watchos", SUPPORTED_PLATFORMS="watchos watchsimulator", TARGETED_DEVICE_FAMILY="4",
                              WATCHOS_DEPLOYMENT_TARGET="11.0", INFOPLIST_FILE="BojiWatch/Info.plist", GENERATE_INFOPLIST_FILE="NO",
                              CODE_SIGN_ENTITLEMENTS="BojiWatch/BojiWatch.entitlements", ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon", SKIP_INSTALL="YES"))
test_configs = configs("test", dict(common, PRODUCT_BUNDLE_IDENTIFIER="com.jakksey.boji.fitness.uitests",
                              GENERATE_INFOPLIST_FILE="YES", TEST_TARGET_NAME="Boji"))
proxy = obj("proxy", f"isa = PBXContainerItemProxy; containerPortal = {uid('project')}; proxyType = 1; remoteGlobalIDString = {uid('appTarget')}; remoteInfo = Boji;")
dependency = obj("dependency", f"isa = PBXTargetDependency; target = {uid('appTarget')}; targetProxy = {proxy};")
widget_proxy = obj("widgetProxy", f"isa = PBXContainerItemProxy; containerPortal = {uid('project')}; proxyType = 1; remoteGlobalIDString = {uid('widgetTarget')}; remoteInfo = BojiWidgets;")
widget_dependency = obj("widgetDependency", f"isa = PBXTargetDependency; target = {uid('widgetTarget')}; targetProxy = {widget_proxy};")
watch_proxy = obj("watchProxy", f"isa = PBXContainerItemProxy; containerPortal = {uid('project')}; proxyType = 1; remoteGlobalIDString = {uid('watchTarget')}; remoteInfo = BojiWatch;")
watch_dependency = obj("watchDependency", f"isa = PBXTargetDependency; target = {uid('watchTarget')}; targetProxy = {watch_proxy};")
watch_target = obj("watchTarget", f'isa = PBXNativeTarget; buildConfigurationList = {watch_configs}; buildPhases = ({watch_sources},{watch_frameworks},{watch_resources},); buildRules = (); dependencies = (); name = BojiWatch; productName = BojiWatch; productReference = {watch_product}; productType = "com.apple.product-type.application";')
widget_target = obj("widgetTarget", f'isa = PBXNativeTarget; buildConfigurationList = {widget_configs}; buildPhases = ({widget_sources},{widget_frameworks},{widget_resources},); buildRules = (); dependencies = (); name = BojiWidgets; productName = BojiWidgets; productReference = {widget_product}; productType = "com.apple.product-type.app-extension";')
app_target = obj("appTarget", f'isa = PBXNativeTarget; buildConfigurationList = {app_configs}; buildPhases = ({app_sources},{app_frameworks},{app_resources},{app_vectors},{app_embed},{app_embed_watch},); buildRules = (); dependencies = ({widget_dependency},{watch_dependency},); name = Boji; productName = Boji; productReference = {app_product}; productType = "com.apple.product-type.application";')
test_target = obj("testTarget", f'isa = PBXNativeTarget; buildConfigurationList = {test_configs}; buildPhases = ({test_sources},{test_frameworks},{test_resources},); buildRules = (); dependencies = ({dependency},); name = BojiUITests; productName = BojiUITests; productReference = {test_product}; productType = "com.apple.product-type.bundle.ui-testing";')
obj("project", f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 2660; TargetAttributes = {{ {app_target} = {{ CreatedOnToolsVersion = 26.6; }}; {widget_target} = {{ CreatedOnToolsVersion = 26.6; }}; {watch_target} = {{ CreatedOnToolsVersion = 26.6; }}; {test_target} = {{ CreatedOnToolsVersion = 26.6; TestTargetID = {app_target}; }}; }}; }}; buildConfigurationList = {project_configs}; compatibilityVersion = "Xcode 14.0"; developmentRegion = zh_CN; hasScannedForEncodings = 0; knownRegions = (zh_CN,en,Base,); mainGroup = {main_group}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({app_target},{widget_target},{watch_target},{test_target},);')
(project / "project.pbxproj").write_text("// !$*UTF8*$!\n{\narchiveVersion = 1; classes = {}; objectVersion = 56;\nobjects = {\n" + "\n".join(objects) + "\n};\nrootObject = " + uid("project") + ";\n}\n")
scheme_dir = project / "xcshareddata/xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)
def build_ref(target, product, name):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:Boji.xcodeproj"/>'
app_ref = build_ref(app_target, "Boji.app", "Boji")
test_ref_xml = build_ref(test_target, "BojiUITests.xctest", "BojiUITests")
(scheme_dir / "Boji.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2660" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app_ref}</BuildActionEntry>
</BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables>
<TestableReference skipped="NO" parallelizable="NO">{test_ref_xml}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO"><BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
print("iOS 项目已生成。")

watch_ref_xml = build_ref(watch_target, "BojiWatch.app", "BojiWatch")
(scheme_dir / "BojiWatch.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2660" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{watch_ref_xml}</BuildActionEntry>
</BuildActionEntries></BuildAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO"><BuildableProductRunnable runnableDebuggingMode="0">{watch_ref_xml}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" useCustomWorkingDirectory="NO"><BuildableProductRunnable runnableDebuggingMode="0">{watch_ref_xml}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
