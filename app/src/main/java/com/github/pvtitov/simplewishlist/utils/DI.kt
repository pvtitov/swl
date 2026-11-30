package com.github.pvtitov.simplewishlist.utils

import android.content.Context
import com.github.pvtitov.noserver.NoServer
import com.github.pvtitov.simplewishlist.BuildConfig
import com.github.pvtitov.simplewishlist.data.datasource.LocalDataSourceImpl
import com.github.pvtitov.simplewishlist.data.datasource.RemoteDataSourceDefault
import com.github.pvtitov.simplewishlist.data.repository.LocalRepository
import com.github.pvtitov.simplewishlist.data.repository.RemoteRepositoryDefault
import com.github.pvtitov.simplewishlist.domain.interactor.Interactor
import com.github.pvtitov.simplewishlist.domain.interactor.InteractorDefault
import com.github.pvtitov.simplewishlist.utils.logger.Logger
import com.github.pvtitov.simplewishlist.utils.logger.LoggerDefault
import java.io.File

object DI {

    private lateinit var filesDir: File

    val interactor: Interactor by lazy {
        InteractorDefault(
            remoteRepository = RemoteRepositoryDefault(RemoteDataSourceDefault()),
            localRepository = LocalRepository(LocalDataSourceImpl(File(filesDir, LOCAL_CACHE_FILE_NAME)))
        )
    }

    val logger: Logger by lazy {
        LoggerDefault
    }

    /** Call before [interactor] is first used. */
    fun init(context: Context) {
        filesDir = context.filesDir
        NoServer.configure(BuildConfig.GOOGLE_WEB_CLIENT_ID, BuildConfig.GOOGLE_API_KEY)
    }

    // Also excluded from backups in res/xml/backup_rules.xml and data_extraction_rules.xml.
    private const val LOCAL_CACHE_FILE_NAME = "local_cache.json"
}
