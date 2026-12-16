# OBASK Data Collect

Data collection and preprocessing pipeline for for the Ontology Based Application Starter Kit

WARNING:_OBASK tools originated with work carried out to support the [Virtual Fly Brain](virtualflybrain.org) project, the [Allen Cell-Type Knowledge Explorer](https://knowledge.brain-map.org/celltypes) and the [Cell Annotation Platform](celltype.info). Work to split this out into OBASK tools is currently ongoing and so code on this repo should be considered Alpha and may be subject to breaking changes._

## Image

The image is `python:3.13-slim` with a Java 21 runtime, ROBOT (pinned by version and sha256) and SHACL.

Exporting a Neo4j KB to OWL (`EXPORT_KB_TO_OWL=true`) needs the VFB_neo4j scripts and their Python packages, which are left out by default. To include them, build with:

```
docker build --build-arg WITH_VFB_NEO4J=true -t pipeline-collectdata .
```
