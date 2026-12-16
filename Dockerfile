# syntax=docker/dockerfile:1

# A Java 21 runtime (JRE only, no compiler) copied into a slim Python image. The old
# image was python:3.6 (full Debian 11, end-of-life) with default-jdk, maven and the
# Python/PostgreSQL build headers, none of which the pipeline uses at run time.
ARG PYTHON_IMAGE=python:3.13-slim-trixie
ARG JRE_IMAGE=eclipse-temurin:21-jre-noble

FROM ${JRE_IMAGE} AS jre

FROM ${PYTHON_IMAGE}

COPY --from=jre /opt/java/openjdk /opt/java/openjdk
ENV JAVA_HOME=/opt/java/openjdk

VOLUME /logs
VOLUME /out

# from compose args
ARG CONF_REPO
ARG CONF_BRANCH

ENV CONF_BASE=/opt/conf_base
ENV CONF_DIR=${CONF_BASE}/config/collectdata

ENV WORKSPACE=/opt/OBASK
ENV VOLUMEDATA=/out
ENV VALIDATE=true
ENV VALIDATESHEX=true
# ENV VALIDATESHACL=true
ENV VALIDATESHACL=false
ENV REMOVE_EMBARGOED_DATA=true
ENV REMOVE_UNSAT_CAUSING_AXIOMS=true
# These are potential causes of unsatisfiability:
# DisjointClasses DisjointUnion DifferentIndividuals NegativeObjectPropertyAssertion
# NegativeDataPropertyAssertion FunctionalObjectProperty InverseFunctionalObjectProperty
# ReflexiveObjectProperty IrrefexiveObjectProperty ObjectPropertyDomain ObjectPropertyRange
# DisjointObjectProperties FunctionalDataProperty DataPropertyDomain DataPropertyRange DisjointDataProperties"

# Merged/reasoned debugging files in /out/obask_debugging. Nothing downstream reads
# them and they take several minutes to build, so they are off by default.
ENV BUILD_DEBUG_ARTIFACTS=false

# How many per-file ROBOT jobs run at once, and the JVM options each one gets
# (heap, and a 2-CPU cap so N jobs use about 2N cores). Can be overridden in the
# project's config.env.
ENV PARALLEL_JOBS=4
ENV PARALLEL_ROBOT_ARGS="-Xmx8G -XX:ActiveProcessorCount=2"

ENV UNSAT_AXIOM_TYPES="DisjointClasses DisjointUnion DifferentIndividuals DisjointObjectProperties DisjointDataProperties"

# FOR STAGING, CURRENTLY ONLY prod and dev are supported. If set to dev
# Datasets will only be embargoed if they are not staged.
ENV STAGING=prod

ENV PATH="/opt/OBASK/:/opt/OBASK/shacl/bin:/opt/java/openjdk/bin:${PATH}"

ENV VFB_NEO4J_SRC=${WORKSPACE}/VFB_neo4j
ENV GITBRANCH=kbold2new_neo4j_v4
ENV PYTHONPATH=${WORKSPACE}/VFB_neo4j/src/

# Run-time tools only: wget/curl for downloads, pigz for the final compression and
# gawk for the scripts. unzip is only needed while building and is removed below.
RUN apt-get -qq update && \
    apt-get -qq -y install --no-install-recommends ca-certificates curl wget pigz gawk unzip && \
    rm -rf /var/lib/apt/lists/*

# biblio_crawler.py needs requests and rdflib.
RUN pip install --no-cache-dir requests rdflib

RUN mkdir -p $CONF_BASE $WORKSPACE

###### ROBOT ######
# Pinned by version and sha256. To try another release, pass --build-arg ROBOT_VERSION=...
# with its ROBOT_JAR_SHA256 (or an empty one to skip the check).
ARG ROBOT_VERSION=v1.9.11
ARG ROBOT_JAR_SHA256=53cd275c8e4c0dad1fc2c1c34174876795cd7d6b6926e1444adcbb0cb3c7ab26
ENV ROBOT_VERSION=${ROBOT_VERSION}
ENV ROBOT_ARGS=-Xmx20G
RUN wget -q https://github.com/ontodev/robot/releases/download/$ROBOT_VERSION/robot.jar -O $WORKSPACE/robot.jar && \
    if [ -n "$ROBOT_JAR_SHA256" ]; then echo "$ROBOT_JAR_SHA256  $WORKSPACE/robot.jar" | sha256sum -c - ; fi && \
    wget -q https://raw.githubusercontent.com/ontodev/robot/$ROBOT_VERSION/bin/robot -O $WORKSPACE/robot && \
    chmod +x $WORKSPACE/robot && \
    robot --version

###### SHACL ######
# Only used when VALIDATESHACL=true.
ENV SHACL_VERSION=1.3.2
RUN wget -q https://repo1.maven.org/maven2/org/topbraid/shacl/$SHACL_VERSION/shacl-$SHACL_VERSION-bin.zip -O /tmp/shacl.zip && \
    unzip -q /tmp/shacl.zip -d $WORKSPACE && \
    mv $WORKSPACE/shacl-$SHACL_VERSION $WORKSPACE/shacl && \
    rm /tmp/shacl.zip && \
    chmod +x $WORKSPACE/shacl/bin/shaclvalidate.sh $WORKSPACE/shacl/bin/shaclinfer.sh && \
    apt-get -qq -y purge unzip

###### VFB Neo4j Python Libraries ########
# Only needed with EXPORT_KB_TO_OWL=true (neo4j_kb_export.py). Off by default, which
# keeps git, pandas and the PostgreSQL driver out of the image. Build with
# --build-arg WITH_VFB_NEO4J=true to include them.
ARG WITH_VFB_NEO4J=false
RUN if [ "$WITH_VFB_NEO4J" = true ]; then \
      apt-get -qq update && apt-get -qq -y install --no-install-recommends git && \
      rm -rf /var/lib/apt/lists/* && \
      pip install --no-cache-dir pandas psycopg2-binary base36 && \
      git clone --quiet --depth 1 --branch ${GITBRANCH} https://github.com/VirtualFlyBrain/VFB_neo4j.git ${VFB_NEO4J_SRC} ; \
    fi

###### Copy pipeline files ########
# Last, so that a change to the scripts only rebuilds these layers.
COPY --chmod=755 process.sh $WORKSPACE/process.sh
COPY scripts $WORKSPACE/scripts

CMD ["/opt/OBASK/process.sh"]
