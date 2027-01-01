#!/usr/bin/env python3
"""Regenerates WristDeck.xcodeproj. Source folders are synchronised groups, so adding a Swift
file never needs a project edit; re-run this only when targets or build settings change."""
import hashlib, os, json
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEAM = ""
BASE = "dev.krtx.wristdeck"
def uid(k): return hashlib.md5(k.encode()).hexdigest()[:24].upper()
objs = {}
def add(key, isa, **kw):
    objs[uid(key)] = dict(isa=isa, **kw); return uid(key)
def ser(v, ind=1):
    t = "\t" * ind
    if isinstance(v, dict): return "{\n" + "".join(f"{t}\t{json.dumps(k)} = {ser(x, ind+1)};\n" for k, x in v.items()) + t + "}"
    if isinstance(v, list): return "(\n" + "".join(f"{t}\t{ser(x, ind+1)},\n" for x in v) + t + ")"
    return json.dumps(str(v))

common = {
    "SWIFT_VERSION": "5.0", "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1",
    "DEVELOPMENT_TEAM": TEAM, "CODE_SIGN_STYLE": "Automatic", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "CLANG_ENABLE_MODULES": "YES", "ALWAYS_SEARCH_USER_PATHS": "NO", "SWIFT_EMIT_LOC_STRINGS": "NO",
    "MACOSX_DEPLOYMENT_TARGET": "15.0", "IPHONEOS_DEPLOYMENT_TARGET": "18.0", "WATCHOS_DEPLOYMENT_TARGET": "11.0",
    "GENERATE_INFOPLIST_FILE": "YES", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
}
debug = {"SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "ONLY_ACTIVE_ARCH": "YES", "DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES", "GCC_OPTIMIZATION_LEVEL": "0"}
release = {"SWIFT_COMPILATION_MODE": "wholemodule", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym"}
def configs(key, settings, d={}, r={}):
    a = add(key+"D", "XCBuildConfiguration", name="Debug", buildSettings={**settings, **d})
    b = add(key+"R", "XCBuildConfiguration", name="Release", buildSettings={**settings, **r})
    return add(key+"CL", "XCConfigurationList", buildConfigurations=[a, b], defaultConfigurationIsVisible="0", defaultConfigurationName="Release")

pkg = add("pkg", "XCLocalSwiftPackageReference", relativePath="Packages/WristDeckCore")
shared = add("g.Shared", "PBXFileSystemSynchronizedRootGroup", path="Apps/Shared", name="Shared", sourceTree="<group>")
targets, products, groups = {}, [], [shared]
def target(name, folder, product, settings, extra_phases=[], deps=[]):
    g = add("g."+folder, "PBXFileSystemSynchronizedRootGroup", path="Apps/"+folder, name=folder, sourceTree="<group>")
    groups.append(g)
    prod = add("p."+name, "PBXFileReference", explicitFileType="wrapper.application", includeInIndex="0", path=product+".app", sourceTree="BUILT_PRODUCTS_DIR")
    products.append(prod)
    dep = add("pd."+name, "XCSwiftPackageProductDependency", productName="WristDeckCore")
    bf = add("bf."+name, "PBXBuildFile", productRef=dep)
    phases = [add("s."+name, "PBXSourcesBuildPhase", buildActionMask="2147483647", files=[], runOnlyForDeploymentPostprocessing="0"),
              add("f."+name, "PBXFrameworksBuildPhase", buildActionMask="2147483647", files=[bf], runOnlyForDeploymentPostprocessing="0"),
              add("r."+name, "PBXResourcesBuildPhase", buildActionMask="2147483647", files=[], runOnlyForDeploymentPostprocessing="0")] + extra_phases
    targets[name] = add("t."+name, "PBXNativeTarget", name=name, productName=name, productType="com.apple.product-type.application",
        productReference=prod, buildConfigurationList=configs("c."+name, settings), buildPhases=phases, buildRules=[], dependencies=deps,
        fileSystemSynchronizedGroups=[g, shared], packageProductDependencies=[dep])
    return prod

target("WristDeckMac", "Mac", "WristDeck", {
    "SDKROOT": "macosx", "PRODUCT_NAME": "WristDeck", "PRODUCT_BUNDLE_IDENTIFIER": BASE + ".mac",
    "INFOPLIST_FILE": "Config/Mac-Info.plist", "CODE_SIGN_ENTITLEMENTS": "Config/Mac.entitlements",
    "CODE_SIGN_STYLE": "Manual", "CODE_SIGN_IDENTITY": "Apple Development", "PROVISIONING_PROFILE_SPECIFIER": "", "CODE_SIGN_INJECT_BASE_ENTITLEMENTS[config=Release]": "NO",
    "ENABLE_HARDENED_RUNTIME": "YES", "COMBINE_HIDPI_IMAGES": "YES",
    "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/../Frameworks"})
watch = target("WristDeckWatch", "Watch", "WristDeckWatch", {
    "SDKROOT": "watchos", "SUPPORTED_PLATFORMS": "watchos watchsimulator", "TARGETED_DEVICE_FAMILY": "4", "PRODUCT_NAME": "WristDeckWatch",
    "PRODUCT_BUNDLE_IDENTIFIER": BASE + ".ios.watchkitapp", "INFOPLIST_FILE": "Config/Watch-Info.plist", "CODE_SIGN_ENTITLEMENTS": "Config/Watch.entitlements",
    "INFOPLIST_KEY_WKCompanionAppBundleIdentifier": BASE + ".ios", "INFOPLIST_KEY_CFBundleDisplayName": "WristDeck",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown",
    "SKIP_INSTALL": "YES", "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks"})
proj = uid("project")
proxy = add("proxy", "PBXContainerItemProxy", containerPortal=proj, proxyType="1", remoteGlobalIDString=uid("t.WristDeckWatch"), remoteInfo="WristDeckWatch")
dep = add("dep", "PBXTargetDependency", target=uid("t.WristDeckWatch"), targetProxy=proxy)
ebf = add("ebf", "PBXBuildFile", fileRef=watch, settings={"ATTRIBUTES": ["RemoveHeadersOnCopy"]})
embed = add("embed", "PBXCopyFilesBuildPhase", name="Embed Watch Content", buildActionMask="2147483647", dstPath="$(CONTENTS_FOLDER_PATH)/Watch", dstSubfolderSpec="16", files=[ebf], runOnlyForDeploymentPostprocessing="0")
target("WristDeckiPhone", "iPhone", "WristDeck-iOS", {
    "SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "TARGETED_DEVICE_FAMILY": "1", "PRODUCT_NAME": "WristDeck-iOS",
    "PRODUCT_BUNDLE_IDENTIFIER": BASE + ".ios", "INFOPLIST_FILE": "Config/iPhone-Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName": "WristDeck", "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks"}, [embed], [dep])
pg = add("g.products", "PBXGroup", name="Products", children=products, sourceTree="<group>")
main = add("g.main", "PBXGroup", children=groups+[pg], sourceTree="<group>")
objs[proj] = dict(isa="PBXProject", attributes={"BuildIndependentTargetsInParallel": "1", "LastUpgradeCheck": "2700"},
    buildConfigurationList=configs("c.project", common, debug, release), developmentRegion="en", hasScannedForEncodings="0",
    knownRegions=["en", "Base"], mainGroup=main, packageReferences=[pkg], preferredProjectObjectVersion="77",
    productRefGroup=pg, projectDirPath="", projectRoot="", targets=list(targets.values()))
out = "// !$*UTF8*$!\n" + ser({"archiveVersion": "1", "classes": {}, "objectVersion": "77", "objects": objs, "rootObject": proj}, 0) + "\n"
open(os.path.join(ROOT, "WristDeck.xcodeproj/project.pbxproj"), "w").write(out)
open(os.path.join(ROOT, "WristDeck.xcworkspace/contents.xcworkspacedata"), "w").write('<?xml version="1.0" encoding="UTF-8"?>\n<Workspace version="1.0">\n  <FileRef location="group:WristDeck.xcodeproj"/>\n</Workspace>\n')
print("ok")
