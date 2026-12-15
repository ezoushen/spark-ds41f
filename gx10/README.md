# Four-node GX10 ring

Branch `gx10/1214-ring` starts at [spark-ds41f-1214](https://github.com/christopherowen/spark-ds41f/releases/tag/spark-ds41f-1214) (`585cf27ce`). The upstream engine and default recipe are unchanged. The [ring profile](ds41f-1214-ring.json) selects TP=4, a separate 1214 Engram cache and the pinned Mike7jaz 27-layer vector at alpha 0.65. Both aliases use the same 1214 weights. Only `deepseek-v4.1-flash-weightless` uses steering. The regular alias is `deepseek-v4.1-flash`.

## Configure a site

Start with the upstream [setup guide](../docs/setup.md). The cables follow **1 → 2 → 4 → 3 → 1**, with node 1 serving the API on port 8000. Use a checkout at `~/projects/spark-ds41f` on each machine. The following paths are relative to its root.

* Use [nodes-ring4.example.json](nodes-ring4.example.json) as a template for `config/nodes-ring4.local.json`. Replace the SSH user, host names, management addresses, interfaces and fabric settings. Management addresses in 192.0.2.0/24 and fabric addresses in 10.88.0.0/16 are examples. Keep the routes, interface selection, node map and launchers consistent.
* Merge [site.example.json](site.example.json) into the ignored `config/site.json`. Review the fan policy and management interface. The example points at this fork and branch. Each node's Git origin must agree with the site. See [carrying a site change](../docs/setup.md#carrying-a-site-change-of-your-own) before switching an existing deployment.
* Install [Mediaware](mediaware/README.md) on all four nodes and start its CPU converter on node 1. Both aliases can then read inline PDFs, WAV audio and MP4 video.
* Copy the ring profile to `config/ds41f-1214-ring.local.json`. Follow the upstream prerequisites for weights, vector, images and the memory guard. Run `bin/spark --cluster-config config/ds41f-1214-ring.local.json doctor` before starting. Keep the original site files for rollback.

## Switch models through sparkDash

Install [lanes/ds41f-ring](lanes/ds41f-ring) under `~/lanes` on node 1. The optional GLM launchers go under `~/lanes` on node 3 with the [GLM recipe](https://github.com/ezoushen/GLM-5.3-Flash-1210-DGX-Spark/tree/fix-tp2-badchunk-solo-step) at `~/GLM-5.3-Flash-1210-DGX-Spark`. Register each lane's start and stop scripts with [sparkDash](https://github.com/ezoushen/sparkDash/tree/gx10/2.91.0).

**Schedule downtime before switching.** Start can stop the other model, replace routes, install forwarding rules and replace containers even with `DRY_RUN=1`. The ring supervisor watches all ranks and limits automatic restarts. Use its stop script for intentional stops. The optional [link setup](cluster-link.sh) changes system settings, including the time zone. [Link validation](validate-link.sh) runs bandwidth tests and stops existing perftest processes. Review both scripts before use.

## Checks and rollback

* [check-live.sh](checks/check-live.sh) checks one running node against the profile, container, mounted vector and memory guard. It reports the image digest for comparison between nodes.
* On the head, `python3 gx10/checks/smoke.py 8108c1f477ea07125394e8be834696f6f9b13cfe` checks the two aliases, context length, parallel calls and the upstream image fixture. `python3 gx10/checks/grounding.py --strict` checks token handling. These scripts use loopback on port 8000.
* [agents.py](checks/agents.py) writes JSON lines for both aliases. Capture a baseline as `original-cases.jsonl` and the candidate as `g27-cases.jsonl` in a scratch directory, then run [compare.py](checks/compare.py) with arguments `original g27` there. The [other profiles](profiles/) are comparison inputs.
* To undo the vector change, restore the previous 1214 profile and restart through the lane. The [1209 recovery files](rollback/) are historical and require a separate 1209 checkout with upstream tags and history. They reproduce the scheduler and sampling fixes used before the 1214 release. Do not apply them to 1214.
