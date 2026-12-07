import Foundation

/**
 * Reads a page of comments or replies. Newer responses keep each comment's
 * text and author in `frameworkUpdates` (entities, looked up by key) and only
 * the order in the list; older ones put everything in `commentRenderer`.
 */
public enum CommentsParser {
    public static func parse(_ json: JSON) -> CommentsPage {
        var entities: [String: JSON] = [:]
        var toolbarStates: [String: JSON] = [:]
        var surfaces: [String: JSON] = [:]
        for mutation in json[path: "frameworkUpdates", "entityBatchUpdate", "mutations"].array {
            guard let key = mutation["entityKey"].string else { continue }
            let payload = mutation["payload"]
            if payload["commentEntityPayload"].exists { entities[key] = payload["commentEntityPayload"] }
            if payload["engagementToolbarStateEntityPayload"].exists { toolbarStates[key] = payload["engagementToolbarStateEntityPayload"] }
            if payload["engagementToolbarSurfaceEntityPayload"].exists { surfaces[key] = payload["engagementToolbarSurfaceEntityPayload"] }
        }

        var page = CommentsPage()
        var items: [JSON] = []
        for action in json["onResponseReceivedEndpoints"].array {
            for (_, value) in action.object {
                items.append(contentsOf: value["continuationItems"].array)
            }
        }

        for item in items {
            if item["commentsHeaderRenderer"].exists {
                let header = item["commentsHeaderRenderer"]
                page.countText = header["countText"].text
                page.createParams = header.find("createCommentEndpoint")["createCommentParams"].string
                page.sortTokens = header.find("subMenuItems").array.compactMap { entry in
                    guard let title = entry["title"].string,
                          let token = entry.find("continuationCommand")["token"].string else { return nil }
                    return (title, token)
                }
            } else if item["commentThreadRenderer"].exists {
                let thread = item["commentThreadRenderer"]
                var comment = viewModelComment(thread[path: "commentViewModel", "commentViewModel"], entities: entities, toolbarStates: toolbarStates, surfaces: surfaces)
                    ?? classicComment(thread[path: "comment", "commentRenderer"])
                if comment != nil {
                    let replies = thread[path: "replies", "commentRepliesRenderer"]
                    if let token = replies.find("continuationItemRenderer").exists ? ItemExtractor.continuationToken(replies.find("continuationItemRenderer")) : nil {
                        comment!.repliesToken = token
                    }
                    if comment!.replyCount == 0, let text = replies["viewReplies"].find("text").text, let n = Format.parseCount(text) {
                        comment!.replyCount = Int(n)
                    }
                    page.comments.append(comment!)
                }
            } else if item["commentViewModel"].exists {
                // Replies come as bare view models.
                if let c = viewModelComment(item["commentViewModel"], entities: entities, toolbarStates: toolbarStates, surfaces: surfaces) {
                    page.comments.append(c)
                }
            } else if item["commentRenderer"].exists {
                if let c = classicComment(item["commentRenderer"]) { page.comments.append(c) }
            } else if item["continuationItemRenderer"].exists {
                page.continuation = ItemExtractor.continuationToken(item["continuationItemRenderer"])
            }
        }
        return page
    }

    static func viewModelComment(_ model: JSON, entities: [String: JSON], toolbarStates: [String: JSON], surfaces: [String: JSON] = [:]) -> Comment? {
        guard model.exists, let key = model["commentKey"].string, let entity = entities[key] else { return nil }
        let properties = entity["properties"]
        let author = entity["author"]
        let toolbar = entity["toolbar"]
        let state = model["toolbarStateKey"].string.flatMap { toolbarStates[$0] }
        let likes = toolbar["likeCountNotliked"].string?.trimmingCharacters(in: .whitespaces)
        let surface = model["toolbarSurfaceKey"].string.flatMap { surfaces[$0] } ?? .null
        var comment = Comment(
            id: properties["commentId"].string ?? model["commentId"].string ?? key,
            author: author["displayName"].string ?? "",
            authorAvatar: author["avatarThumbnailUrl"].string.flatMap(Thumbnails.fixURL),
            authorChannelId: author["channelId"].string,
            text: properties[path: "content", "content"].string ?? "",
            publishedText: properties["publishedTime"].string,
            likesText: (likes?.isEmpty ?? true) ? nil : likes,
            replyCount: toolbar["replyCount"].string.flatMap { Format.parseCount($0) }.map(Int.init) ?? 0,
            isPinned: model["pinnedText"].exists,
            isHearted: state?["heartState"].string == "TOOLBAR_HEART_STATE_HEARTED",
            isCreator: author["isCreator"].bool ?? false
        )
        comment.isLiked = state?["likeState"].string == "TOOLBAR_LIKE_STATE_LIKED"
        let liked = toolbar["likeCountLiked"].string?.trimmingCharacters(in: .whitespaces)
        comment.likesTextLiked = (liked?.isEmpty ?? true) ? nil : liked
        comment.likeAction = surface["likeCommand"].find("performCommentActionEndpoint")["action"].string
        comment.unlikeAction = surface["unlikeCommand"].find("performCommentActionEndpoint")["action"].string
        comment.replyParams = surface["replyCommand"].find("createReplyParams").string
        return comment
    }

    static func classicComment(_ r: JSON) -> Comment? {
        guard r.exists, let id = r["commentId"].string else { return nil }
        return Comment(
            id: id,
            author: r["authorText"].text ?? "",
            authorAvatar: Thumbnails.best(r[path: "authorThumbnail", "thumbnails"]),
            authorChannelId: r[path: "authorEndpoint", "browseEndpoint", "browseId"].string,
            text: r["contentText"].text ?? "",
            publishedText: r["publishedTimeText"].text,
            likesText: r["voteCount"].text,
            replyCount: r["replyCount"].int ?? 0,
            isPinned: r["pinnedCommentBadge"].exists,
            isHearted: r.find("creatorHeart")["creatorHeartRenderer"]["isHearted"].bool ?? false,
            isCreator: r["authorIsChannelOwner"].bool ?? false
        )
    }
}
