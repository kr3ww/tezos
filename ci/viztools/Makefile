




OUTPUT="pipeline-merge-train"
merge-train-child:
	${PWD}/ci/viztools/gitlab-ci-to-dot-multiple.py "${PWD}/.gitlab/ci/pipelines/merge_train.yml" "${PWD}/.gitlab/ci/pipelines/debian_repository_partial_auto.yml" "${PWD}/.gitlab/ci/pipelines/rpm_repository_partial_auto.yml" "${PWD}/.gitlab/ci/pipelines/homebrew_auto.yml" > ${OUTPUT}.dot
	dot -Tpng ${OUTPUT}.dot -o ${OUTPUT}.png
	open ${OUTPUT}.png

merge-train:
	${PWD}/ci/viztools/gitlab-ci-to-dot-multiple.py "${PWD}/.gitlab/ci/pipelines/merge_train.yml" > ${OUTPUT}.dot
	dot -Tpng ${OUTPUT}.dot -o ${OUTPUT}.png
	open ${OUTPUT}.png
