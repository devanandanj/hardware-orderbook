import os
import shutil
import sys

import vitis

here = os.path.dirname(os.path.abspath(__file__))
xsa = os.path.abspath(sys.argv[1])
ws = os.path.join(here, "build")
shutil.rmtree(ws, ignore_errors=True)

client = vitis.create_client()
client.set_workspace(ws)

platform = client.create_platform_component(
    name="zed_pfm", hw_design=xsa, cpu="ps7_cortexa9_0", os="standalone", domain_name="a9"
)
platform.get_domain("a9").set_lib("xilffs")
platform.build()

app = client.create_app_component(
    name="app", platform=client.find_platform_in_repos("zed_pfm"), domain="a9"
)
app.import_files(from_loc=here, files=["main.c"], is_skip_copy_sources=True)
app.build()

vitis.dispose()
