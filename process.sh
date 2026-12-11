#!/bin/bash

set -e

echo "process started"
echo "Start: obask-pipeline-collectdata"
echo "OBASK_TIME:"
date

OBASK_FULL_DIR=/tmp/obask_fullontologies
OBASK_SLICES_DIR=/tmp/obask_slices
OBASK_DOWNLOAD_DIR=/tmp/obask_download
OBASK_DEBUG_DIR=/tmp/obask_debugging
OBASK_FINAL=/out
OBASK_FINAL_DEBUG=/out/obask_debugging
SCRIPTS=${WORKSPACE}/VFB_neo4j/src/uk/ac/ebi/vfb/neo4j/
LOCAL_ONTOLOGIES_DIR=${CONF_DIR}/local_ontologies
SPARQL_DIR=${CONF_DIR}/sparql
SHACL_DIR=${CONF_DIR}/shacl
KB_FILE=$OBASK_DOWNLOAD_DIR/kb.owl
SCRIPTS_DIR=${WORKSPACE}/scripts

# Ontology lists from the project config. Prefer the obask_ name; fall back to the
# legacy vfb_ name so existing project configs keep working.
config_list_file() {
  if [ -f "${CONF_DIR}/obask_$1" ]; then
    echo "${CONF_DIR}/obask_$1"
  elif [ -f "${CONF_DIR}/vfb_$1" ]; then
    echo "${CONF_DIR}/vfb_$1"
  else
    echo "ERROR: ${CONF_DIR}/obask_$1 not found (legacy name vfb_$1 is also accepted)." >&2
    return 1
  fi
}
FULLONTOLOGIES_FILE=$(config_list_file fullontologies.txt)
SLICES_FILE=$(config_list_file slices.txt)

## get remote configs
echo "Sourcing remote config"
source ${CONF_DIR}/config.env

export ROBOT_JAVA_ARGS=${ROBOT_ARGS}

echo "** Collecting Data! **"

echo 'START' >> ${WORKSPACE}/tick.out
## tail -f ${WORKSPACE}/tick.out >&1 &>&1

echo "** Creating temporary directories.. **"
cd ${WORKSPACE}
ls -l $OBASK_FINAL
find $OBASK_FINAL -mindepth 1 -maxdepth 1 ! -name 'local_ontologies' -exec rm -rf {} +
ls -l $OBASK_FINAL
rm -rf $OBASK_FULL_DIR $OBASK_SLICES_DIR $OBASK_DOWNLOAD_DIR $OBASK_DEBUG_DIR $OBASK_FINAL_DEBUG
mkdir $OBASK_FULL_DIR $OBASK_SLICES_DIR $OBASK_DOWNLOAD_DIR $OBASK_DEBUG_DIR $OBASK_FINAL_DEBUG

echo "OBASK_TIME:"
date

# Check if there are any .owl files in the directory
if compgen -G "${LOCAL_ONTOLOGIES_DIR}/*.owl" > /dev/null; then
    echo "** Copying files from ${LOCAL_ONTOLOGIES_DIR} to $OBASK_DOWNLOAD_DIR"
    for file in "${LOCAL_ONTOLOGIES_DIR}"/*.owl;
    do
        echo "Copying $file to $OBASK_DOWNLOAD_DIR"
        cp "$file" "$OBASK_DOWNLOAD_DIR"
    done
else
    echo "No .owl files found in ${LOCAL_ONTOLOGIES_DIR}. Nothing to copy."
fi

echo '** Downloading relevant ontologies.. **'
# Temp fix
# Robust downloader: filename = <8-char-hash>_<basename>
while read -r url; do
  # Trim & strip CRLF
  url=$(echo "$url" | tr -d '\r' | xargs)

  # Basename (e.g., cl.owl)
  base=$(basename "$url")

  # Short, deterministic hash from full URL
  if command -v md5sum >/dev/null 2>&1; then
    hash=$(echo -n "$url" | md5sum | cut -c1-8)
  else
    hash=$(echo -n "$url" | sha256sum | cut -c1-8)
  fi

  # Build: <hash>_<basename>
  name="${hash}_${base}"
  out="${OBASK_DOWNLOAD_DIR}/${name}"

  echo "Downloading $url → $out"
  wget -q -N -O "$out" "$url"

  echo -e "${url}\t${name}" >> "${OBASK_DOWNLOAD_DIR}/download_manifest.tsv"
done < "${FULLONTOLOGIES_FILE}"

# wget -N -P $OBASK_DOWNLOAD_DIR -i ${FULLONTOLOGIES_FILE}

echo '** Downloading relevant ontology slices.. **'
wget -N -P $OBASK_SLICES_DIR -i ${SLICES_FILE}

echo "Export KB to OWL: "$EXPORT_KB_TO_OWL
if [ "$EXPORT_KB_TO_OWL" = true ]; then
  echo "OBASK_TIME:"
  date

  echo '** Exporting KB to OWL **'

  echo ${KBserver}
  echo ${KBuser}
  echo ${KBpassword}
  curl -i -X POST ${KBserver}/db/neo4j/tx/commit -u ${KBuser}:${KBpassword} -H 'Content-Type: application/json' -d '{"statements": [{"statement": "MATCH (c) REMOVE c.label_rdfs RETURN c"}]}' >> ${OBASK_DEBUG_DIR}/neo4j_remove_rdfs_label.txt
  curl -i -X POST ${KBserver}/db/neo4j/tx/commit -u ${KBuser}:${KBpassword} -H 'Content-Type: application/json' -d '{"statements": [{"statement": "MATCH (p) WHERE EXISTS(p.label) SET p.label_rdfs=[] + p.label"}]}' >> ${OBASK_DEBUG_DIR}/neo4j_change_label_to_rdfs.txt
  curl -i -X POST ${KBserver}/db/neo4j/tx/commit -u ${KBuser}:${KBpassword} -H 'Content-Type: application/json' -d '{"statements": [{"statement": "MATCH (n:Entity) WHERE exists(n.block) DETACH DELETE n"}]}' >> ${OBASK_DEBUG_DIR}/neo4j_change_label_to_rdfs.txt
  curl -i -X POST ${KBserver}/db/neo4j/tx/commit -u ${KBuser}:${KBpassword} -H 'Content-Type: application/json' -d '{"statements": [{"statement": "MATCH ()-[r]-() WHERE exists(r.block) DELETE r"}]}' >> ${OBASK_DEBUG_DIR}/neo4j_change_label_to_rdfs.txt

  python3 ${SCRIPTS}neo4j_kb_export.py ${KBserver} ${KBuser} ${KBpassword} ${KB_FILE}

  echo "OBASK_TIME:"
  date


  if [ "$REMOVE_EMBARGOED_DATA" = true ]; then
    echo '** Deleting embargoed data.. **'
    robot query -f csv -i ${KB_FILE} --query ${SPARQL_DIR}/embargoed_datasets_${STAGING}.sparql ${OBASK_FINAL}/embargoed_datasets.txt

    echo 'First 10 embargoed datasets: '
    head -10 ${OBASK_FINAL}/embargoed_datasets.txt

    echo 'Embargoed datasets: select_embargoed_channels'
    robot query -f csv -i ${KB_FILE} --query ${SPARQL_DIR}/select_embargoed_channels_${STAGING}.sparql ${OBASK_DOWNLOAD_DIR}/embargoed_channels.txt
    echo 'Embargoed datasets: select_embargoed_images'
    robot query -f csv -i ${KB_FILE} --query ${SPARQL_DIR}/select_embargoed_images_${STAGING}.sparql ${OBASK_DOWNLOAD_DIR}/embargoed_images.txt
    echo 'Embargoed datasets: select_embargoed_datasets'
    robot query -f csv -i ${KB_FILE} --query ${SPARQL_DIR}/select_embargoed_datasets_${STAGING}.sparql ${OBASK_DOWNLOAD_DIR}/embargoed_datasets.txt

    echo 'Embargoed data: Removing everything'
    cat ${OBASK_DOWNLOAD_DIR}/embargoed_channels.txt ${OBASK_DOWNLOAD_DIR}/embargoed_images.txt ${OBASK_DOWNLOAD_DIR}/embargoed_datasets.txt | sort | uniq > ${OBASK_FINAL}/remove_embargoed.txt
    robot remove --input ${KB_FILE} --term-file ${OBASK_FINAL}/remove_embargoed.txt --output ${KB_FILE}.tmp.owl
    mv ${KB_FILE}.tmp.owl ${KB_FILE}

    echo "OBASK_TIME:"
    date
  fi

## end if [ "$EXPORT_KB_TO_OWL" = true ]
fi

echo 'Merging all input ontologies.'
cd $OBASK_DOWNLOAD_DIR
for i in *.owl; do
    [ -f "$i" ] || break
    echo "Merging: "$i
    ${WORKSPACE}/robot merge --input $i -o "$i.tmp.owl" && mv "$i.tmp.owl" "$i"
done
for i in *.owl.gz; do
    [ -f "$i" ] || break
    echo "Merging: "$i
    ${WORKSPACE}/robot merge --input $i -o "$i.tmp.owl" && mv "$i.tmp.owl" "$i.owl"
done

echo 'Copy all OWL files to output directory..'
cp $OBASK_DOWNLOAD_DIR/*.owl $OBASK_FINAL
cp $OBASK_DOWNLOAD_DIR/*.owl $OBASK_DEBUG_DIR

echo 'Creating slices for external ontologies: Extracting seeds.'
cd $OBASK_DOWNLOAD_DIR
for i in *.owl; do
    [ -f "$i" ] || break
    seedfile=$i"_terms.txt"
    echo "Extracting seed from: "$i
    ${WORKSPACE}/robot query -f csv -i $i --query ${SPARQL_DIR}/terms.sparql $seedfile
done

cat *_terms.txt | sort | uniq > ${OBASK_FINAL}/seed.txt

echo "OBASK_TIME:"
date

echo 'Creating slices for external ontologies: Extracting modules'
cd $OBASK_SLICES_DIR
for i in *.owl; do
    [ -f "$i" ] || break
    echo "Processing: "$i
    mod=$i"_module.owl"
    ${WORKSPACE}/robot extract -i $i -T ${OBASK_FINAL}/seed.txt --method BOT -o $mod
    cp $mod $OBASK_FINAL
    cp $mod $OBASK_DEBUG_DIR
done

echo "OBASK_TIME:"
date

echo 'Create debugging files for pipeline..'
cd $OBASK_DEBUG_DIR
robot merge --inputs "*.owl" remove --axioms "disjoint" --output $OBASK_FINAL_DEBUG/obask-dependencies-merged.owl
if [ "$EXPORT_KB_TO_OWL" = true ]; then
  robot merge -i kb.owl -i fbbt.owl --output $OBASK_FINAL_DEBUG/obask-kb_fbbt.owl
fi
robot reason --reasoner ELK --input $OBASK_FINAL_DEBUG/obask-dependencies-merged.owl --output $OBASK_FINAL_DEBUG/obask-dependencies-reasoned.owl


if [ "$REMOVE_UNSAT_CAUSING_AXIOMS" = true ]; then
  echo 'Removing all possible sources for unsatisfiable classes and inconsistency...'
  cd $OBASK_FINAL
  for i in *.owl; do
      [ -f "$i" ] || break
      echo "Processing: "$i
      ${WORKSPACE}/robot remove --input $i --term "http://www.w3.org/2002/07/owl#Nothing" --axioms logical --preserve-structure false \
        remove --axioms "${UNSAT_AXIOM_TYPES}" --preserve-structure false -o "$i.tmp.owl"
      mv "$i.tmp.owl" "$i"
  done
fi

echo "Crawl bibliographic data: "$COLLECT_BIBLIO_DATA
if [ "$COLLECT_BIBLIO_DATA" = true ]; then
  echo 'Collecting bibliographic data from lookup services...'
  cd $OBASK_FINAL
  for i in *.owl; do
      [ -f "$i" ] || break
      echo "Processing: "$i
      terms=${i/.owl/_terms.csv}
      bib=${i/.owl/_biblio.owl}
      ${WORKSPACE}/robot query --input $i --query ${SPARQL_DIR}/select_hasDbXref_relations.sparql $terms
      python3 ${SCRIPTS_DIR}/biblio_crawler.py $i $terms $bib
  done
fi

echo 'Converting all OWL files to gzipped TTL'
cd $OBASK_FINAL
for i in *.owl; do
    [ -f "$i" ] || break
    echo "Processing: "$i
    ${WORKSPACE}/robot convert --input $i -f ttl --output $i".ttl"
    if [ "$i" == "kb.owl" ] && [ "$VALIDATE" = true ]; then
      if [ "$VALIDATESHACL" = true ]; then
        echo "Validating KB with SHACL.."
        shaclvalidate.sh -datafile "$i.ttl" -shapesfile $SHACL_DIR/kb.shacl > $OBASK_FINAL/validation.txt
      fi
    fi
done


gzip -f *.ttl

echo "End: obask-pipeline-collectdata"
echo "OBASK_TIME:"
date
echo "process complete"
