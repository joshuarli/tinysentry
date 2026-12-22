from snuba.settings import CLUSTERS as BASE
from snuba.settings.settings_self_hosted import *

CLUSTERS = [
    {
        **BASE[0],
        "single_node": False,
        "cluster_name": "tinysentry",
        "distributed_cluster_name": "tinysentry",
    }
]
