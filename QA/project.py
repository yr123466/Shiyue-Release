"""Generate a temporary UI testing project. Never modify the release target."""
from pathlib import Path
import hashlib, shutil, plistlib, subprocess, xml.etree.ElementTree as ET

project = Path('Smoke.xcodeproj')
shutil.copytree('Shiyue.xcodeproj',project)
path = project/'project.pbxproj'
data = plistlib.loads(subprocess.check_output(['plutil','-convert','xml1','-o','-',str(path)]))
objects = data['objects']
root = objects[data['rootObject']]
app = root['targets'][0]
def add(isa, **values):
    key = hashlib.sha1((isa + repr(values)).encode()).hexdigest()[:24].upper()
    objects[key] = dict(isa=isa, **values)
    return key
file = add('PBXFileReference',lastKnownFileType='sourcecode.swift',path='QA/Smoke.swift',sourceTree='<group>')
product = add('PBXFileReference',explicitFileType='wrapper.cfbundle',path='SmokeTests.xctest',sourceTree='BUILT_PRODUCTS_DIR')
objects[root['mainGroup']]['children'].append(file)
objects[root['productRefGroup']]['children'].append(product)
build = add('PBXBuildFile',fileRef=file)
phase = add('PBXSourcesBuildPhase',buildActionMask='2147483647',files=[build],runOnlyForDeploymentPostprocessing='0')
proxy = add('PBXContainerItemProxy',containerPortal=data['rootObject'],proxyType='1',remoteGlobalIDString=app,remoteInfo='Shiyue')
dep = add('PBXTargetDependency',target=app,targetProxy=proxy)
settings = dict(TEST_TARGET_NAME='Shiyue',PRODUCT_NAME='SmokeTests',PRODUCT_BUNDLE_IDENTIFIER='com.yr123466.Shiyue.Smoke',GENERATE_INFOPLIST_FILE='YES',TARGETED_DEVICE_FAMILY='1,2',SWIFT_VERSION='5.0',CODE_SIGN_STYLE='Automatic')
configs = [add('XCBuildConfiguration',name=n,buildSettings=settings) for n in ['Debug','Release']]
config = add('XCConfigurationList',buildConfigurations=configs,defaultConfigurationIsVisible='0',defaultConfigurationName='Debug')
target = add('PBXNativeTarget',buildConfigurationList=config,buildPhases=[phase],buildRules=[],dependencies=[dep],name='SmokeTests',productName='SmokeTests',productReference=product,productType='com.apple.product-type.bundle.ui-testing')
root['targets'].append(target)
root['attributes']['TargetAttributes']={target:{'TestTargetID':app}}
path.write_bytes(plistlib.dumps(data))
scheme=project/'xcshareddata/xcschemes/Shiyue.xcscheme'
xml=ET.parse(scheme)
for node in xml.iter('BuildableReference'):
    node.set('ReferencedContainer','container:Smoke.xcodeproj')
build_actions=xml.find('.//BuildActionEntries')
attrs=dict(BuildableIdentifier='primary',BlueprintIdentifier=target,BuildableName='SmokeTests.xctest',BlueprintName='SmokeTests',ReferencedContainer='container:Smoke.xcodeproj')
action=ET.SubElement(build_actions,'BuildActionEntry',buildForTesting='YES',buildForRunning='NO',buildForProfiling='NO',buildForArchiving='NO',buildForAnalyzing='NO')
ET.SubElement(action,'BuildableReference',**attrs)
test=ET.SubElement(xml.find('.//Testables'),'TestableReference',skipped='NO')
ET.SubElement(test,'BuildableReference',**attrs)
xml.write(scheme,encoding='utf-8',xml_declaration=True)
